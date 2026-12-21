#!/usr/bin/env bash
# Gateway + CoreDNS wiring that every URL in the lab depends on.
source "$(dirname "$0")/../lib.sh"
ROOT="$(repo_root)"
gw="$(kubectl kustomize "$ROOT/platform/gateway")" || fail "render platform/gateway"

host="$(yq 'select(.kind=="Gateway" and .metadata.name=="platform") | .spec.listeners[] | select(.name=="platform") | .hostname' <<<"$gw")"
assert_eq '*.localtest.me' "$host" "platform listener hostname"
np="$(yq 'select(.kind=="Service" and .metadata.name=="gateway-nodeport") | .spec.ports[0].nodePort' <<<"$gw")"
assert_eq 30443 "$np" "gateway-nodeport nodePort"
tp="$(yq 'select(.kind=="Service" and .metadata.name=="gateway-nodeport") | .spec.ports[0].targetPort' <<<"$gw")"
assert_eq 10443 "$tp" "gateway-nodeport targets Envoy's shifted 443"

corefile="$(yq '.data.Corefile' "$ROOT/platform/coredns/coredns.yaml")"
assert_contains "$corefile" 'rewrite name regex (.*)\.localtest\.me gateway-nodeport.envoy-gateway-system.svc.cluster.local' "CoreDNS rewrites *.localtest.me to the gateway"

hp="$(yq '.nodes[0].extraPortMappings[] | select(.containerPort==30443) | .hostPort' "$ROOT/kind/cluster.yaml")"
assert_eq 443 "$hp" "kind maps host 443 to nodePort 30443"

# kind has no LoadBalancer: Envoy's own Service must be ClusterIP or the Gateway never gets an address
# (PROGRAMMED=False) and Argo CD reports gateway-config as Progressing forever.
ep="$(yq 'select(.kind=="GatewayClass") | .spec.parametersRef.name' <<<"$gw")"
assert_eq "envoy-proxy" "$ep" "GatewayClass points at EnvoyProxy envoy-proxy"
st="$(yq 'select(.kind=="EnvoyProxy" and .metadata.name=="envoy-proxy") | .spec.provider.kubernetes.envoyService.type' <<<"$gw")"
assert_eq "ClusterIP" "$st" "Envoy Service is ClusterIP (no LoadBalancer in kind)"

# Sync-wave ordering: a route whose backend arrives in a later wave stays Degraded and blocks that wave forever.
gwr="$(kubectl kustomize "$ROOT/platform/gateway" | yq -N 'select(.kind=="HTTPRoute") | .metadata.name' | sort | tr '\n' ' ')"
assert_eq "argocd " "$gwr" "wave-1 gateway-config only routes Argo CD (installed before it)"
assert_eq "platform/sites/local" "$(yq .spec.source.path "$ROOT/platform/bootstrap/root.yaml")" "local root app reads platform/sites/local"
w() { yq '.metadata.annotations["argocd.argoproj.io/sync-wave"]' "$ROOT/platform/sites/local/$1.yaml"; }
assert_file "$ROOT/platform/sites/local/platform-routes.yaml" "platform-routes app exists"
[ "$(w platform-routes)" -eq "$(w kargo)" ] && [ "$(w platform-routes)" -eq "$(w dex)" ] || fail "platform-routes must share dex/kargo's wave"
pass "dex/kargo routes sync in the same wave as their backends"

# The shared Gateway's health is the Gateway's own Programmed condition. Client listeners wait for certificates
# that tenant apps create in a later wave; if Argo CD rolled those up, bootstrap would stop at wave 1.
lua="$(yq '.configs.cm["resource.customizations.health.gateway.networking.k8s.io_Gateway"]' "$ROOT/platform/argocd/values.yaml")"
assert_contains "$lua" 'Programmed' "Argo CD Gateway health uses the Gateway-level Programmed condition"

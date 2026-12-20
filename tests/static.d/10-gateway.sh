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

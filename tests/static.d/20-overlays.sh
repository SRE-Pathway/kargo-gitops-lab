#!/usr/bin/env bash
# Each client's dev/stage/prod overlay lands in its own namespace, on its own hostname, with the right env.
source "$(dirname "$0")/../lib.sh"
ROOT="$(repo_root)"
gw="$(kubectl kustomize "$ROOT/platform/gateway")" || fail "render platform/gateway"

for cdir in "$ROOT"/clients/*/; do
  c="$(basename "$cdir")"; [ "$c" == "_template" ] && continue
  for env in dev stage prod; do
    out="$(kubectl kustomize "$cdir/app/overlays/$env")" || fail "render $c/$env"
    ns="$(yq -N 'select(.metadata.namespace != null) | .metadata.namespace' <<<"$out" | sort -u | tr '\n' ' ')"
    assert_eq "$c-$env " "$ns" "$c/$env: every object in namespace $c-$env"
    host="$(yq 'select(.kind=="HTTPRoute") | .spec.hostnames[0]' <<<"$out")"
    assert_eq "app.$env.$c.localtest.me" "$host" "$c/$env: hostname"
    sec="$(yq 'select(.kind=="HTTPRoute") | .spec.parentRefs[0].sectionName' <<<"$out")"
    assert_eq "client-$c" "$sec" "$c/$env: route attaches to listener client-$c"
    e="$(yq 'select(.kind=="Deployment") | .spec.template.spec.containers[0].env[] | select(.name=="ENVIRONMENT") | .value' <<<"$out")"
    assert_eq "$env" "$e" "$c/$env: ENVIRONMENT"
    cl="$(yq 'select(.kind=="Deployment") | .spec.template.spec.containers[0].env[] | select(.name=="CLIENT") | .value' <<<"$out")"
    assert_eq "$c" "$cl" "$c/$env: CLIENT"
    img="$(yq 'select(.kind=="Deployment") | .spec.template.spec.containers[0].image' <<<"$out")"
    assert_eq "ghcr.io/sre-pathway/sample-app" "${img%%:*}" "$c/$env: image repo"
  done
  lh="$(yq "select(.kind==\"Gateway\") | .spec.listeners[] | select(.name==\"client-$c\") | .hostname" <<<"$gw")"
  assert_eq "*.$c.localtest.me" "$lh" "$c: Gateway listener client-$c"
  sel="$(yq "select(.kind==\"Gateway\") | .spec.listeners[] | select(.name==\"client-$c\") | .allowedRoutes.namespaces.selector.matchLabels.tenant" <<<"$gw")"
  assert_eq "$c" "$sel" "$c: only tenant=$c namespaces may attach to client-$c"
done

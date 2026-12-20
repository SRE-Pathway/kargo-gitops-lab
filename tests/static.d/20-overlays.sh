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
    assert_eq "client-$c-$env" "$sec" "$c/$env: route attaches to listener client-$c-$env"
    e="$(yq 'select(.kind=="Deployment") | .spec.template.spec.containers[0].env[] | select(.name=="ENVIRONMENT") | .value' <<<"$out")"
    assert_eq "$env" "$e" "$c/$env: ENVIRONMENT"
    cl="$(yq 'select(.kind=="Deployment") | .spec.template.spec.containers[0].env[] | select(.name=="CLIENT") | .value' <<<"$out")"
    assert_eq "$c" "$cl" "$c/$env: CLIENT"
    uid="$(yq 'select(.kind=="Deployment") | .spec.template.spec.securityContext.runAsUser // .spec.template.spec.containers[0].securityContext.runAsUser' <<<"$out")"
    [[ "$uid" =~ ^[1-9][0-9]*$ ]] || fail "$c/$env: runAsUser must be a numeric non-root UID (got '$uid'); runAsNonRoot can't check a named user"
    pass "$c/$env: numeric non-root runAsUser"
    img="$(yq 'select(.kind=="Deployment") | .spec.template.spec.containers[0].image' <<<"$out")"
    assert_eq "ghcr.io/sre-pathway/sample-app" "${img%%:*}" "$c/$env: image repo"
  done
  for env in dev stage prod; do
    l="client-$c-$env"
    lh="$(yq "select(.kind==\"Gateway\") | .spec.listeners[] | select(.name==\"$l\") | .hostname" <<<"$gw")"
    assert_eq "*.$env.$c.localtest.me" "$lh" "$c: Gateway listener $l"
    sel="$(yq -o=json -I=0 "select(.kind==\"Gateway\") | .spec.listeners[] | select(.name==\"$l\") | .allowedRoutes.namespaces.selector.matchLabels" <<<"$gw" | jq -cS .)"
    assert_eq "{\"env\":\"$env\",\"tenant\":\"$c\"}" "$sel" "$c: only namespace tenant=$c,env=$env may attach to $l"
  done
done

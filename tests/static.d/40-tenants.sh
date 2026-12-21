#!/usr/bin/env bash
# Every client is the template with its name filled in, fenced by quotas, network policies and its own AppProject,
# and the ApplicationSets generate exactly the real clients (never _template).
source "$(dirname "$0")/../lib.sh"
ROOT="$(repo_root)"
ENVS="dev stage prod"
yqd() { yq -N "$@"; }

[ -d "$ROOT/clients/_template" ] || fail "clients/_template missing"
clients=()
for d in "$ROOT"/clients/*/; do c="$(basename "$d")"; [ "$c" == "_template" ] || clients+=("$c"); done
assert_eq "cvs homedepot verizon" "${clients[*]}" "clients present"

for c in "${clients[@]}"; do
  # same shape as the template
  d="$(diff -r <(cd "$ROOT/clients/_template" && find . -type f | sort) <(cd "$ROOT/clients/$c" && find . -type f | sort))"
  assert_eq "" "$d" "$c: same files as _template"
  fde="$(yq -N 'select(.kind=="ServiceAccount") | .metadata.annotations["rbac.kargo.akuity.io/claims"]' "$ROOT/clients/$c/kargo/fde.yaml" | jq -r '.email[0]')"
  assert_nonempty "$fde" "$c: has an FDE"
  while IFS= read -r f; do
    if ! diff -q <(sed "s/__CLIENT__/$c/g; s/__FDE__/$fde/g" "$ROOT/clients/_template/$f") "$ROOT/clients/$c/$f" >/dev/null; then
      fail "$c/$f differs from _template with the name filled in"
    fi
  done < <(cd "$ROOT/clients/_template" && find . -type f)
  pass "$c: identical to _template with __CLIENT__=$c __FDE__=$fde"

  out="$(kubectl kustomize "$ROOT/clients/$c/sites/local")" || fail "render clients/$c/sites/local"
  assert_eq "-1" "$(yqd 'select(.kind=="Project") | .metadata.annotations["argocd.argoproj.io/sync-wave"]' <<<"$out")" "$c: Kargo Project sync-wave -1"
  assert_eq "$c" "$(yqd "select(.kind==\"Namespace\" and .metadata.name==\"$c\") | .metadata.labels.tenant" <<<"$out")" "$c: Kargo namespace labelled tenant=$c"
  assert_eq "" "$(yqd 'select(.kind=="Deployment" or .kind=="HTTPRoute") | .kind' <<<"$out")" "$c: app workloads are not in the tenant app (Kargo renders them)"

  for e in $ENVS; do
    ns="$c-$e"
    assert_eq "$c $e" "$(yqd "select(.kind==\"Namespace\" and .metadata.name==\"$ns\") | .metadata.labels.tenant + \" \" + .metadata.labels.env" <<<"$out")" "$ns: labels tenant=$c env=$e"
    q="$(yq -N -o=json -I=0 "select(.kind==\"ResourceQuota\" and .metadata.namespace==\"$ns\") | .spec.hard" <<<"$out" | jq -cS .)"
    assert_eq '{"limits.cpu":"2","limits.memory":"2Gi","pods":"10","requests.cpu":"1","requests.memory":"1Gi"}' "$q" "$ns: ResourceQuota"
    lr="$(yq -N -o=json -I=0 "select(.kind==\"LimitRange\" and .metadata.namespace==\"$ns\") | .spec.limits[0] | {\"type\": .type, \"defaultRequest\": .defaultRequest, \"default\": .default}" <<<"$out" | jq -cS .)"
    assert_eq '{"default":{"cpu":"200m","memory":"128Mi"},"defaultRequest":{"cpu":"50m","memory":"64Mi"},"type":"Container"}' "$lr" "$ns: LimitRange"
    np="$(yqd "select(.kind==\"NetworkPolicy\" and .metadata.namespace==\"$ns\") | .metadata.name" <<<"$out" | sort | tr '\n' ' ')"
    assert_eq "allow-from-gateway allow-same-namespace default-deny-ingress " "$np" "$ns: three NetworkPolicies"
    assert_eq "envoy-gateway-system" "$(yqd "select(.kind==\"NetworkPolicy\" and .metadata.namespace==\"$ns\" and .metadata.name==\"allow-from-gateway\") | .spec.ingress[0].from[0].namespaceSelector.matchLabels[\"kubernetes.io/metadata.name\"]" <<<"$out")" "$ns: gateway may reach the app"
    assert_eq '{}' "$(yq -N -o=json -I=0 "select(.kind==\"NetworkPolicy\" and .metadata.namespace==\"$ns\" and .metadata.name==\"allow-same-namespace\") | .spec.ingress[0].from[0].podSelector" <<<"$out")" "$ns: same-namespace pods allowed"
    assert_eq '["Ingress"]' "$(yq -N -o=json -I=0 "select(.kind==\"NetworkPolicy\" and .metadata.namespace==\"$ns\" and .metadata.name==\"default-deny-ingress\") | .spec.policyTypes" <<<"$out")" "$ns: default deny ingress"
  done

  ap="$(yq -N -o=json "select(.kind==\"AppProject\" and .metadata.name==\"$c\")" <<<"$out")"
  assert_eq "argocd" "$(jq -r .metadata.namespace <<<"$ap")" "$c: AppProject in argocd"
  assert_eq "$c-dev $c-prod $c-stage" "$(jq -r '[.spec.destinations[].namespace] | sort | join(" ")' <<<"$ap")" "$c: AppProject destinations only $c-*"
  assert_eq "[]" "$(jq -c '.spec.clusterResourceWhitelist' <<<"$ap")" "$c: AppProject allows no cluster-scoped resources"
  assert_eq '["https://github.com/SRE-Pathway/kargo-gitops-lab.git"]' "$(jq -c '.spec.sourceRepos' <<<"$ap")" "$c: AppProject source repo"
done

# new-client.sh reproduces an existing client exactly, adds its listeners, and refuses bad names
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/platform" && cp -R "$ROOT/clients" "$ROOT/scripts" "$tmp/" && cp -R "$ROOT/platform/gateway" "$tmp/platform/"
LAB_ROOT="$tmp" bash "$ROOT/scripts/new-client.sh" test-x --fde carl@cvs.lab >/dev/null || fail "new-client.sh test-x failed"
while IFS= read -r f; do
  diff -q <(sed 's/test-x/cvs/g' "$tmp/clients/test-x/$f") "$ROOT/clients/cvs/$f" >/dev/null || fail "new-client test-x: $f differs from cvs"
done < <(cd "$ROOT/clients/cvs" && find . -type f)
pass "new-client.sh test-x == cvs with the name swapped"
for e in $ENVS; do
  lh="$(yq ".spec.listeners[] | select(.name==\"client-test-x-$e\") | .hostname" "$tmp/platform/gateway/gateway.yaml")"
  assert_eq "*.$e.test-x.localtest.me" "$lh" "new-client.sh adds listener client-test-x-$e"
done
assert_fails "new-client refuses an existing client" env LAB_ROOT="$tmp" bash "$ROOT/scripts/new-client.sh" cvs --fde a@b.lab
assert_fails "new-client refuses a non-DNS name" env LAB_ROOT="$tmp" bash "$ROOT/scripts/new-client.sh" Bad_Name --fde a@b.lab
assert_fails "new-client refuses _template" env LAB_ROOT="$tmp" bash "$ROOT/scripts/new-client.sh" _template --fde a@b.lab
for bad in default platform kargo argocd dex gateway cert-manager kube-system envoy-gateway-system homedepot-dev cvs-prod; do
  assert_fails "new-client refuses reserved/colliding name $bad" env LAB_ROOT="$tmp" bash "$ROOT/scripts/new-client.sh" "$bad" --fde a@b.lab
done
assert_fails "new-client refuses a client without an FDE" env LAB_ROOT="$tmp" bash "$ROOT/scripts/new-client.sh" acme

# ApplicationSets: the real clients only
as="$(kubectl kustomize "$ROOT/platform/tenants")" || fail "render platform/tenants"
for name in tenants tenant-envs; do
  gen="$(yq -N -o=json "select(.kind==\"ApplicationSet\" and .metadata.name==\"$name\") | .spec.generators[0]" <<<"$as")"
  dirs="$(jq -c '[.. | objects | select(has("directories")) | .directories[]] | sort_by(.path)' <<<"$gen")"
  assert_eq '[{"path":"clients/*/sites/local"},{"exclude":true,"path":"clients/_template/sites/local"}]' "$dirs" "AppSet $name: clients/*/sites/local minus _template"
done
envs="$(yq -N -o=json 'select(.metadata.name=="tenant-envs") | .spec.generators[0].matrix.generators' <<<"$as" | jq -c '[.[] | select(has("list")) | .list.elements[].env]')"
assert_eq '["dev","stage","prod"]' "$envs" "AppSet tenant-envs: dev, stage, prod"
t="$(yq -N -o=json 'select(.metadata.name=="tenant-envs") | .spec.template' <<<"$as")"
assert_eq '{{index .path.segments 1}}-{{.env}}' "$(jq -r .metadata.name <<<"$t")" "tenant-envs app name <client>-<env>"
assert_eq '{{index .path.segments 1}}:{{.env}}' "$(jq -r '.metadata.annotations["kargo.akuity.io/authorized-stage"]' <<<"$t")" "tenant-envs lets Stage <client>:<env> update it"
assert_eq 'env/local/{{index .path.segments 1}}/{{.env}}' "$(jq -r .spec.source.targetRevision <<<"$t")" "tenant-envs tracks env/local/<client>/<env>"
assert_eq '{{index .path.segments 1}}' "$(jq -r .spec.project <<<"$t")" "tenant-envs app in the client's own AppProject"
assert_eq '{{index .path.segments 1}}-{{.env}}' "$(jq -r .spec.destination.namespace <<<"$t")" "tenant-envs destination <client>-<env>"
tt="$(yq -N -o=json 'select(.metadata.name=="tenants") | .spec.template' <<<"$as")"
assert_eq '{{index .path.segments 1}}-tenant' "$(jq -r .metadata.name <<<"$tt")" "tenants app name <client>-tenant"
assert_eq '{{.path.path}}' "$(jq -r .spec.source.path <<<"$tt")" "tenants app reads clients/<client>/sites/local"
pass "40-tenants"

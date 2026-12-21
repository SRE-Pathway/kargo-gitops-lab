#!/usr/bin/env bash
# Each client's FDE can view and promote in their own Kargo Project, view/sync their own Argo CD apps,
# and read pods/logs in their own namespaces. Never admin, never another client.
source "$(dirname "$0")/../lib.sh"
ROOT="$(repo_root)"
declare -A FDE=([homedepot]=alice@homedepot.lab [verizon]=vic@verizon.lab [cvs]=carl@cvs.lab)

for c in "${!FDE[@]}"; do
  f="${FDE[$c]}"
  out="$(kubectl kustomize "$ROOT/clients/$c/sites/local")" || fail "render clients/$c/sites/local"
  j="$(yq -N -o=json -I=0 '.' <<<"$out" | jq -sc .)"

  assert_eq "" "$(jq -r '.[] | select(.kind=="RoleBinding" or .kind=="ClusterRoleBinding") | select(.roleRef.name=="kargo-admin" or .roleRef.name=="admin" or .roleRef.name=="cluster-admin") | .metadata.name' <<<"$j")" "$c: no binding to an admin role"

  sa="$(jq -c --arg c "$c" '.[] | select(.kind=="ServiceAccount" and .metadata.name=="fde" and .metadata.namespace==$c)' <<<"$j")"
  assert_nonempty "$sa" "$c: ServiceAccount fde in Kargo namespace $c"
  claims="$(jq -r '.metadata.annotations["rbac.kargo.akuity.io/claims"]' <<<"$sa" | jq -cS .)"
  assert_eq "{\"email\":[\"$f\"]}" "$claims" "$c: Kargo claims map exactly $f"

  pr="$(jq -c --arg c "$c" '.[] | select(.kind=="Role" and .metadata.name=="fde-promoter" and .metadata.namespace==$c) | .rules' <<<"$j")"
  assert_eq '["dev","prod","stage"]' "$(jq -c '[.[] | select(.resources==["stages"]) | .resourceNames[]] | sort' <<<"$pr")" "$c: fde-promoter promotes stages dev, stage, prod only"
  assert_eq '["promote"]' "$(jq -c '[.[] | select(.resources==["stages"]) | .verbs[]]' <<<"$pr")" "$c: stages verb is promote only"
  # Kargo's promote endpoint checks the caller can create promotions *and* has the promote verb on the Stage.
  assert_eq '["create"]' "$(jq -c '[.[] | select(.resources==["promotions"]) | .verbs[]] | sort' <<<"$pr")" "$c: promotions: create only (Kargo's promote API needs it; no patch/update)"
  assert_eq "2" "$(jq 'length' <<<"$pr")" "$c: fde-promoter has no other rules"
  for rb in fde-promoter:Role fde-viewer:Role; do
    n="${rb%%:*}"
    b="$(jq -c --arg c "$c" --arg n "$n" '.[] | select(.kind=="RoleBinding" and .metadata.name==$n and .metadata.namespace==$c)' <<<"$j")"
    assert_eq "fde" "$(jq -r '.subjects[0].name' <<<"$b")" "$c: RoleBinding $n binds SA fde"
  done
  assert_eq "kargo-viewer" "$(jq -r --arg c "$c" '.[] | select(.kind=="RoleBinding" and .metadata.name=="fde-viewer" and .metadata.namespace==$c) | .roleRef.name' <<<"$j")" "$c: fde-viewer -> kargo-viewer"

  ap="$(jq -c --arg c "$c" '.[] | select(.kind=="AppProject" and .metadata.name==$c)' <<<"$j")"
  role="$(jq -c '.spec.roles[] | select(.name=="fde")' <<<"$ap")"
  assert_eq "[\"$f\"]" "$(jq -c .groups <<<"$role")" "$c: AppProject role fde bound to $f"
  assert_eq "[\"p, proj:$c:fde, applications, get, $c/*, allow\",\"p, proj:$c:fde, applications, sync, $c/*, allow\"]" \
    "$(jq -c '.policies | sort' <<<"$role")" "$c: AppProject role fde = get + sync on $c/* only"
  assert_eq "1" "$(jq '.spec.roles | length' <<<"$ap")" "$c: AppProject has only the fde role"

  for e in dev stage prod; do
    r="$(jq -c --arg ns "$c-$e" '.[] | select(.kind=="Role" and .metadata.name=="fde-readonly" and .metadata.namespace==$ns) | .rules' <<<"$j")"
    assert_eq '["events","pods","pods/log"]' "$(jq -c '[.[].resources[]] | sort' <<<"$r")" "$c-$e: fde-readonly covers pods, pods/log, events"
    assert_eq '["get","list","watch"]' "$(jq -c '[.[].verbs[]] | unique' <<<"$r")" "$c-$e: fde-readonly is read-only"
    assert_eq "User $f" "$(jq -r --arg ns "$c-$e" '.[] | select(.kind=="RoleBinding" and .metadata.name=="fde-readonly" and .metadata.namespace==$ns) | .subjects[0] | .kind + " " + .name' <<<"$j")" "$c-$e: fde-readonly bound to $f"
  done
done

# Dex knows every FDE; Argo CD gives nobody anything by default
dex="$(yq -o=json '.spec.source.helm.valuesObject.config.staticPasswords' "$ROOT/platform/sites/local/dex.yaml")"
assert_eq "alice@homedepot.lab carl@cvs.lab platform@lab vic@verizon.lab" "$(jq -r '[.[].email] | sort | join(" ")' <<<"$dex")" "Dex users"
assert_eq "4" "$(jq '[.[].userID] | unique | length' <<<"$dex")" "Dex userIDs are unique"
av="$ROOT/platform/argocd/values.yaml"
assert_eq "" "$(yq '.configs.rbac["policy.default"]' "$av")" "Argo CD policy.default is empty"
assert_eq "[groups, email]" "$(yq '.configs.rbac.scopes' "$av")" "Argo CD RBAC reads groups and email"
assert_contains "$(yq '.configs.rbac["policy.csv"]' "$av")" "g, platform@lab, role:admin" "platform@lab is Argo CD admin"
assert_eq "https://dex.localtest.me" "$(yq '.configs.cm["oidc.config"]' "$av" | yq .issuer)" "Argo CD OIDC issuer is Dex"
pass "50-rbac"

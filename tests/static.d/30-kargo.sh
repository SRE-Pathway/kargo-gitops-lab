#!/usr/bin/env bash
# Each client's Kargo pipeline: dev from the dev branch, stage from main, prod only after a 30m soak in stage.
source "$(dirname "$0")/../lib.sh"
ROOT="$(repo_root)"

for kdir in "$ROOT"/clients/*/kargo/; do
  c="$(basename "$(dirname "$kdir")")"; [ "$c" == "_template" ] && continue
  out="$(kubectl kustomize "$kdir")" || fail "render $c/kargo"
  sel() { yq -N "select(.kind==\"$1\" and .metadata.name==\"$2\") | $3" <<<"$out"; }

  assert_eq "$c" "$(sel Project "$c" .metadata.name)" "$c: Project $c exists"
  ns="$(yq -N 'select(.kind!="Project" and .kind!="Namespace") | .metadata.namespace' <<<"$out" | sort -u)"
  assert_eq "$c" "$ns" "$c: every namespaced Kargo object is in namespace $c"

  assert_eq "NewestBuild" "$(sel Warehouse dev '.spec.subscriptions[0].image.imageSelectionStrategy')" "$c: Warehouse dev NewestBuild"
  assert_eq '["^dev-"]' "$(yq -N -o=json -I=0 'select(.kind=="Warehouse" and .metadata.name=="dev") | .spec.subscriptions[0].image.allowTagsRegexes' <<<"$out")" "$c: Warehouse dev only dev- tags"
  assert_eq "SemVer" "$(sel Warehouse main '.spec.subscriptions[0].image.imageSelectionStrategy')" "$c: Warehouse main SemVer"
  for w in dev main; do
    assert_eq "ghcr.io/sre-pathway/sample-app" "$(sel Warehouse $w '.spec.subscriptions[0].image.repoURL')" "$c: Warehouse $w repo"
  done

  assert_eq "dev true" "$(sel Stage dev '.spec.requestedFreight[0].origin.name + " " + (.spec.requestedFreight[0].sources.direct|tostring)')" "$c: Stage dev <- Warehouse dev, direct"
  assert_eq "main true" "$(sel Stage stage '.spec.requestedFreight[0].origin.name + " " + (.spec.requestedFreight[0].sources.direct|tostring)')" "$c: Stage stage <- Warehouse main, direct"
  assert_eq "main" "$(sel Stage prod '.spec.requestedFreight[0].origin.name')" "$c: Stage prod <- Warehouse main"
  assert_eq '["stage"]' "$(yq -N -o=json -I=0 'select(.kind=="Stage" and .metadata.name=="prod") | .spec.requestedFreight[0].sources.stages' <<<"$out")" "$c: Stage prod only from stage"
  assert_eq "30m" "$(sel Stage prod '.spec.requestedFreight[0].sources.requiredSoakTime')" "$c: Stage prod requiredSoakTime 30m"
  assert_eq "null" "$(sel Stage prod '.spec.requestedFreight[0].sources.direct')" "$c: Stage prod can't take freight straight from the Warehouse"

  auto="$(yq -N 'select(.kind=="ProjectConfig") | .spec.promotionPolicies[] | select(.autoPromotionEnabled==true) | .stageSelector.name' <<<"$out" | sort | tr '\n' ' ')"
  assert_eq "dev stage " "$auto" "$c: auto-promotion for dev and stage only"

  for s in dev stage prod; do
    assert_eq "promote" "$(sel Stage $s '.spec.promotionTemplate.spec.steps[0].task.name')" "$c: Stage $s uses PromotionTask promote"
  done
  pt="$(yq -N -o=json 'select(.kind=="PromotionTask" and .metadata.name=="promote")' <<<"$out")"
  assert_nonempty "$pt" "$c: PromotionTask promote exists"
  assert_eq "$c" "$(jq -r '.spec.vars[] | select(.name=="client") | .value' <<<"$pt")" "$c: PromotionTask var client"
  push="$(jq -r '.spec.steps[] | select(.uses=="git-push") | .config.targetBranch' <<<"$pt")"
  assert_eq 'env/${{ vars.client }}/${{ ctx.stage }}' "$push" "$c: git-push only to env/<client>/<stage>"
  assert_eq "1" "$(jq '[.spec.steps[] | select(.uses=="git-push")] | length' <<<"$pt")" "$c: exactly one git-push step"
  steps="$(jq -r '[.spec.steps[].uses] | join(",")' <<<"$pt")"
  assert_eq "git-clone,git-clear,kustomize-set-image,kustomize-build,git-commit,git-push,argocd-update" "$steps" "$c: rendered-branch steps in order"
  # Nothing is ever pushed to main: the only branch checked out as main is the read-only ./src
  assert_eq "./src" "$(jq -r '.spec.steps[0].config.checkout[] | select(.branch=="main") | .path' <<<"$pt")" "$c: main is only cloned to ./src"
  assert_eq "./out" "$(jq -r '.spec.steps[] | select(.uses=="git-push") | .config.path' <<<"$pt")" "$c: push from ./out (the env branch)"
done

for e in dev stage prod; do
  app="$ROOT/labs/04-kargo-pipeline/env-apps.yaml"
  [ -f "$app" ] || fail "missing $app"
  a="$(yq -N "select(.metadata.name==\"homedepot-$e\")" "$app")"
  assert_eq "env/homedepot/$e" "$(yq '.spec.source.targetRevision' <<<"$a")" "env app homedepot-$e tracks env/homedepot/$e"
  assert_eq "homedepot:$e" "$(yq '.metadata.annotations["kargo.akuity.io/authorized-stage"]' <<<"$a")" "env app homedepot-$e authorizes Stage homedepot:$e"
  assert_eq "homedepot-$e" "$(yq '.spec.destination.namespace' <<<"$a")" "env app homedepot-$e destination"
done
pass "30-kargo: pipeline shape"

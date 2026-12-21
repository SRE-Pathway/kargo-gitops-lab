#!/usr/bin/env bash
# Lab 06: the isolation matrix. Each FDE, signed in through Dex, can see and release only their own client,
# in Kargo, in Argo CD and in Kubernetes. Every other client is invisible or refused.
source "$(dirname "$0")/../../tests/lib.sh"
declare -A FDE=([homedepot]=alice@homedepot.lab [verizon]=vic@verizon.lab [cvs]=carl@cvs.lab)
CLIENTS=(homedepot verizon cvs)

code() { # <token> <METHOD> <url> [json] -> HTTP status only
  local args=(-s -o /dev/null -w '%{http_code}' --cacert "$HOME/.kargo-lab/ca.crt" -X "$2" -H "Authorization: Bearer $1"
              -H 'Content-Type: application/json')
  [ -n "${4:-}" ] && args+=(-d "$4")
  curl "${args[@]}" "$3"
}
current_freight() { kubectl -n "$1" get stage "$2" -o jsonpath='{.status.freightHistory[0].items.*.name}'; }
denied() { case "$1" in 401|403|404) return 0;; *) return 1;; esac; }

for c in "${CLIENTS[@]}"; do
  f="${FDE[$c]}"
  echo "== $f ($c)"
  KT="$(get_token "$f" kargo)" || fail "$f can't sign in for Kargo"
  AT="$(get_token "$f" argo-cd argo-cd-lab-secret)" || fail "$f can't sign in for Argo CD"

  # Kargo
  # Kargo can't filter the project list per user, so FDEs get no list at all: other clients' names stay hidden
  # (decided 2026-12-20). The FDE opens their project directly at /project/<client>.
  assert_eq "403" "$(code "$KT" GET "$KARGO_URL/v1beta1/projects")" "$f: can't list Kargo projects (no other client names leak)"
  assert_eq "200" "$(code "$KT" GET "$KARGO_URL/v1beta1/projects/$c/stages/prod")" "$f: can open Kargo project $c"
  own="$(current_freight "$c" dev)"; assert_nonempty "$own" "$c dev has freight"
  s="$(code "$KT" POST "$KARGO_URL/v1beta1/projects/$c/stages/dev/promotions" "{\"freight\":\"$own\"}")"
  case "$s" in 2*) pass "$f: can promote in $c (HTTP $s)";; *) fail "$f: promote in own project $c returned $s";; esac
  # Pipeline changes go through git: the FDE can neither delete nor update a Stage through Kargo's API.
  assert_eq "403" "$(code "$KT" DELETE "$KARGO_URL/v1beta1/projects/$c/stages/prod")" "$f: can't delete Stage $c/prod"
  stage="$(kubectl -n "$c" get stage prod -o json | jq -c '{apiVersion, kind, metadata: {name: .metadata.name, namespace: .metadata.namespace}, spec: (.spec | .requestedFreight[0].sources.requiredSoakTime = "1m")}')"
  s="$(curl -s -o /dev/null -w '%{http_code}' --cacert "$HOME/.kargo-lab/ca.crt" -X PUT -H "Authorization: Bearer $KT" \
        -H 'Content-Type: application/yaml' --data-binary "$stage" "$KARGO_URL/v1beta1/resources")"
  assert_eq "30m" "$(kubectl -n "$c" get stage prod -o jsonpath='{.spec.requestedFreight[0].sources.requiredSoakTime}')" "$f: can't shorten the prod soak via the API (HTTP $s)"
  case "$s" in 2*) fail "$f: PUT /v1beta1/resources on Stage $c/prod returned $s";; esac

  # Approving Freight for prod would skip the soak (Kargo authorizes approve with the same promote verb).
  # The platform's ValidatingAdmissionPolicy refuses it for everyone.
  rel="$(kubectl -n "$c" get freight -o json | jq -r '[.items[] | select(.origin.name=="main")] | sort_by(.metadata.creationTimestamp) | last | .metadata.name')"
  s="$(code "$KT" POST "$KARGO_URL/v1beta1/projects/$c/freight/$rel/approve?stage=prod")"
  case "$s" in 2*) fail "$f: approving $rel for prod returned $s (soak bypass)";; esac
  assert_eq "" "$(kubectl -n "$c" get freight "$rel" -o jsonpath='{.status.approvedFor.prod}')" "$f: can't approve Freight for prod (HTTP $s), so the soak can't be skipped"

  # Argo CD
  apps="$(argocd_api "$AT" applications | jq -r '[.items[]?.metadata.name] | sort | join(" ")')"
  assert_eq "$c-dev $c-prod $c-stage" "$apps" "$f: Argo CD lists only $c's env apps"
  s="$(code "$AT" POST "$ARGOCD_URL/api/v1/applications/$c-dev/sync" '{}')"
  assert_eq "200" "$s" "$f: can sync $c-dev"
  s="$(code "$AT" DELETE "$ARGOCD_URL/api/v1/applications/$c-dev")"
  denied "$s" || fail "$f: delete $c-dev returned $s"; pass "$f: can't delete $c-dev (HTTP $s)"

  # Kubernetes
  assert_eq "yes" "$(kubectl auth can-i get pods --as="$f" -n "$c-prod")" "$f: can read pods in $c-prod"
  assert_eq "yes" "$(kubectl auth can-i get pods/log --as="$f" -n "$c-dev")" "$f: can read logs in $c-dev"
  assert_eq "no" "$(kubectl auth can-i create deployments --as="$f" -n "$c-dev" || true)" "$f: can't create deployments in $c-dev"
  assert_eq "no" "$(kubectl auth can-i get secrets --as="$f" -n "$c-dev" || true)" "$f: can't read secrets in $c-dev"

  for o in "${CLIENTS[@]}"; do
    [ "$o" == "$c" ] && continue
    s="$(code "$KT" GET "$KARGO_URL/v1beta1/projects/$o/stages/dev")"
    denied "$s" || fail "$f: GET Kargo stage $o/dev returned $s"; pass "$f: can't see Kargo $o (HTTP $s)"
    theirs="$(current_freight "$o" dev)"
    s="$(code "$KT" POST "$KARGO_URL/v1beta1/projects/$o/stages/dev/promotions" "{\"freight\":\"$theirs\"}")"
    denied "$s" || fail "$f: promote into $o/dev returned $s"; pass "$f: can't promote into $o (HTTP $s)"
    s="$(code "$AT" GET "$ARGOCD_URL/api/v1/applications/$o-dev")"
    denied "$s" || fail "$f: GET Argo CD app $o-dev returned $s"; pass "$f: can't see Argo CD app $o-dev (HTTP $s)"
    s="$(code "$AT" POST "$ARGOCD_URL/api/v1/applications/$o-dev/sync" '{}')"
    denied "$s" || fail "$f: sync $o-dev returned $s"; pass "$f: can't sync $o-dev (HTTP $s)"
    assert_eq "no" "$(kubectl auth can-i get pods --as="$f" -n "$o-dev" || true)" "$f: can't read pods in $o-dev"
  done
done

# The platform team sees everything
PT="$(get_token platform@lab kargo)"
assert_eq "cvs homedepot verizon" "$(kargo_api "$PT" GET projects | jq -r '[.items[].metadata.name] | sort | join(" ")')" "platform@lab sees all Kargo projects"
PA="$(get_token platform@lab argo-cd argo-cd-lab-secret)"
n="$(argocd_api "$PA" applications | jq '[.items[].metadata.name | select(test("-(tenant|dev|stage|prod)$"))] | length')"
assert_eq "12" "$n" "platform@lab sees all 12 tenant apps in Argo CD"
pass "LAB 06"

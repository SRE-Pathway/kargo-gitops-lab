#!/usr/bin/env bash
# Platform guardrails Kargo RBAC can't express: nobody may approve Freight for prod (it would skip the soak).
source "$(dirname "$0")/../lib.sh"
ROOT="$(repo_root)"
out="$(kubectl kustomize "$ROOT/platform/policies")" || fail "render platform/policies"
pol="$(yq -N -o=json 'select(.kind=="ValidatingAdmissionPolicy" and .metadata.name=="no-prod-freight-approval")' <<<"$out")"
assert_nonempty "$pol" "ValidatingAdmissionPolicy no-prod-freight-approval"
assert_eq '["freights","freights/status"]' "$(jq -c '[.spec.matchConstraints.resourceRules[].resources[]] | sort' <<<"$pol")" "policy covers freights and freights/status"
assert_contains "$(jq -r '[.spec.variables[].expression] | join(" ")' <<<"$pol")" "status.approvedFor" "policy inspects status.approvedFor"
assert_eq "Fail" "$(jq -r '.spec.failurePolicy' <<<"$pol")" "policy fails closed"
assert_eq '["Deny"]' "$(yq -N -o=json -I=0 'select(.kind=="ValidatingAdmissionPolicyBinding" and .spec.policyName=="no-prod-freight-approval") | .spec.validationActions' <<<"$out")" "binding denies"
assert_file "$ROOT/platform/sites/local/platform-policies.yaml" "platform-policies app"
pass "60-policies"

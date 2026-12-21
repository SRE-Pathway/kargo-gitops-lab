#!/usr/bin/env bash
# Lab 01: Argo CD is reachable over HTTPS from the laptop AND from inside a pod, and every platform app is healthy.
source "$(dirname "$0")/../../tests/lib.sh"

eventually 300 5 -- lab_curl https://argocd.localtest.me/healthz || fail "argocd.localtest.me/healthz from laptop"
pass "argocd.localtest.me reachable from laptop over HTTPS"

out="$(kubectl run lab01-probe -n argocd --rm -i --restart=Never --quiet --image=curlimages/curl:8.11.1 \
  --overrides='{"spec":{"volumes":[{"name":"ca","configMap":{"name":"lab-ca"}}],"containers":[{"name":"p","image":"curlimages/curl:8.11.1","args":["-fsS","--cacert","/ca/ca.crt","https://argocd.localtest.me/healthz"],"volumeMounts":[{"name":"ca","mountPath":"/ca"}]}]}}' 2>&1)"
assert_contains "$out" "ok" "argocd.localtest.me reachable from inside a pod (CoreDNS rewrite + CA)"

apps_ok() {
  local bad
  # root + project "platform" only: client env apps (Lab 05+) legitimately wait for their first release.
  local j; j="$(kubectl get applications -n argocd -o json | jq '[.items[] | select(.metadata.name=="root" or .spec.project=="platform")]')"
  bad="$(jq -r '.[] | select(.status.sync.status!="Synced" or .status.health.status!="Healthy") | .metadata.name' <<<"$j")"
  [ -z "$bad" ] && [ "$(jq length <<<"$j")" -ge 4 ]
}
eventually 600 10 -- apps_ok || { kubectl get applications -n argocd; fail "platform apps Synced/Healthy"; }
pass "root + platform apps Synced/Healthy"

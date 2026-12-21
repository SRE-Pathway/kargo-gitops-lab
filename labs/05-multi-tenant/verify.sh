#!/usr/bin/env bash
# Lab 05: three clients from one template, each fenced in, each with its own pipeline.
source "$(dirname "$0")/../../tests/lib.sh"
CLIENTS="homedepot verizon cvs"
CURL_IMG=curlimages/curl:8.11.1

# 1. Applications: <client>-tenant and <client>-<env>, all generated, none from _template
apps_json() { kubectl -n argocd get applications -o json; }
eventually 600 10 -- bash -c '
  j="$(kubectl -n argocd get applications -o json)"
  for c in '"$CLIENTS"'; do
    for a in $c-tenant $c-dev $c-stage; do
      jq -e --arg a "$a" ".items[] | select(.metadata.name==\$a) | select(.status.sync.status==\"Synced\" and .status.health.status==\"Healthy\")" <<<"$j" >/dev/null || exit 1
    done
  done'
pass "tenant, dev and stage apps Synced/Healthy for: $CLIENTS"
j="$(apps_json)"
for c in $CLIENTS; do
  # prod has no branch until a client's first prod release; it must be healthy once the branch exists
  if git ls-remote --exit-code --heads https://github.com/SRE-Pathway/kargo-gitops-lab.git "env/local/$c/prod" >/dev/null; then
    s="$(jq -r --arg a "$c-prod" '.items[] | select(.metadata.name==$a) | .status.sync.status + "/" + .status.health.status' <<<"$j")"
    assert_eq "Synced/Healthy" "$s" "$c-prod (released) Synced/Healthy"
  else
    assert_nonempty "$(jq -r --arg a "$c-prod" '.items[] | select(.metadata.name==$a) | .metadata.name' <<<"$j")" "$c-prod exists, waiting for its first prod release"
  fi
  assert_eq "$c" "$(jq -r --arg a "$c-dev" '.items[] | select(.metadata.name==$a) | .spec.project' <<<"$j")" "$c-dev runs in AppProject $c"
done
assert_eq "12" "$(jq '[.items[] | select(.metadata.name | test("-(tenant|dev|stage|prod)$"))] | length' <<<"$j")" "12 tenant Applications"
assert_eq "" "$(jq -r '.items[].metadata.name | select(test("template"))' <<<"$j")" "no Application from _template"

# 2. Kargo: one Project per client
T="$(get_token platform@lab kargo)"
projects="$(kargo_api "$T" GET projects | jq -r '[.items[].metadata.name] | sort | join(" ")')"
assert_eq "cvs homedepot verizon" "$projects" "Kargo has the three client Projects"

# 3. each client's first dev release serves its own name
for c in verizon cvs; do
  eventually 600 10 -- bash -c "curl -fsS --cacert ~/.kargo-lab/ca.crt https://app.dev.$c.localtest.me/ | grep -q 'client=$c env=dev'"
  pass "https://app.dev.$c.localtest.me serves $c"
done

# 4. network: a cvs pod reaches its own app, not Home Depot's
probe() { # <namespace> <url> -> exit code of curl
  kubectl -n "$1" run "probe-$RANDOM" --image=$CURL_IMG --restart=Never --rm -i --quiet \
    --command -- curl -sS -m 5 -o /dev/null "$2" >/dev/null 2>&1
}
probe cvs-dev http://sample-app.cvs-dev.svc:8080/healthz || fail "cvs-dev can't reach its own app"
pass "cvs-dev reaches sample-app.cvs-dev"
if probe cvs-dev http://sample-app.homedepot-dev.svc:8080/healthz; then fail "cvs-dev reached homedepot-dev"; fi
pass "cvs-dev cannot reach sample-app.homedepot-dev (NetworkPolicy)"

# 5. hostnames: cvs can't publish on Home Depot's hostname, by either listener
route() { # <name> <sectionName>
  kubectl apply -f - >/dev/null <<EOF
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: { name: $1, namespace: cvs-dev }
spec:
  parentRefs: [{ name: platform, namespace: gateway, sectionName: $2 }]
  hostnames: ["app.dev.homedepot.localtest.me"]
  rules: [{ backendRefs: [{ name: sample-app, port: 8080 }] }]
EOF
}
accepted() { kubectl -n cvs-dev get httproute "$1" -o jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}'; }
for sec in client-homedepot-dev client-cvs-dev; do
  n="hijack-${sec#client-}"; route "$n" "$sec"
  eventually 60 3 -- bash -c "[ -n \"\$(kubectl -n cvs-dev get httproute $n -o jsonpath='{.status.parents[0].conditions[?(@.type==\"Accepted\")].status}')\" ]"
  assert_eq "False" "$(accepted "$n")" "cvs route for app.dev.homedepot via $sec is not accepted"
  kubectl -n cvs-dev delete httproute "$n" >/dev/null
done
assert_contains "$(lab_curl https://app.dev.homedepot.localtest.me/)" "client=homedepot" "Home Depot dev still serves Home Depot"
pass "LAB 05"

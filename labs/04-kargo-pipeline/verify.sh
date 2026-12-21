#!/usr/bin/env bash
# Lab 04, end to end, through real git pushes and the real Kargo API:
#   merge to dev -> dev auto; merge to main -> stage auto; prod refused during the soak, allowed after it.
# Pushes to SRE-Pathway/sample-app (dev: empty commit; main: VERSION patch bump).
source "$(dirname "$0")/../../tests/lib.sh"
ROOT="$(repo_root)"
APP_DIR="${SAMPLE_APP_DIR:-$ROOT/../sample-app}"
P=homedepot
url() { echo "https://app.$1.$P.localtest.me/"; }
body() { lab_curl "$(url "$1")" 2>/dev/null || true; }
to_seconds() { local d="$1"; case "$d" in *h) echo $(( ${d%h} * 3600 ));; *m) echo $(( ${d%m} * 60 ));; *s) echo "${d%s}";; *) fail "soak '$d'";; esac; }
promote() { # <freight> -> prints "<http code> <body>"
  curl -sS --cacert "$HOME/.kargo-lab/ca.crt" -o /tmp/kargo-promote.$$ -w '%{http_code}' -X POST \
    -H "Authorization: Bearer $T" -H 'Content-Type: application/json' \
    -d "{\"freight\":\"$1\"}" "$KARGO_URL/v1beta1/projects/$P/stages/prod/promotions"
  echo " $(cat /tmp/kargo-promote.$$)"; rm -f /tmp/kargo-promote.$$
}
freight_for() { # <warehouse> <tag> -> freight name
  kubectl -n $P get freight -o json | jq -r --arg w "$1" --arg t "$2" \
    '.items[] | select(.origin.name==$w and .images[0].tag==$t) | .metadata.name' | head -1
}

[ -d "$APP_DIR/.git" ] || fail "sample-app clone not found at $APP_DIR (set SAMPLE_APP_DIR)"
SOAK_RAW="$(kubectl -n $P get stage prod -o jsonpath='{.spec.requestedFreight[0].sources.requiredSoakTime}')"
assert_nonempty "$SOAK_RAW" "Stage prod has a requiredSoakTime"
SOAK="$(to_seconds "$SOAK_RAW")"
echo "soak: $SOAK_RAW (${SOAK}s)"
T="$(get_token platform@lab kargo)"; assert_nonempty "$T" "platform@lab signs in to Dex"
kargo_api "$T" GET "projects/$P/stages/prod" >/dev/null || fail "Kargo API rejects platform@lab"
pass "Kargo API accepts the Dex token"
prod_before="$(body prod)"

# 1. merge to dev -> dev
git -C "$APP_DIR" fetch -q origin
git -C "$APP_DIR" checkout -q dev && git -C "$APP_DIR" pull -q --ff-only
git -C "$APP_DIR" commit -q --allow-empty -m "test(lab04): dev build"
git -C "$APP_DIR" push -q origin dev
sha="$(git -C "$APP_DIR" rev-parse --short=7 HEAD)"
eventually 600 10 -- bash -c "curl -fsS --cacert ~/.kargo-lab/ca.crt $(url dev) | grep -q -- '-$sha '"
pass "dev runs the build of $sha"

# 2. merge to main (release) -> stage
git -C "$APP_DIR" checkout -q main && git -C "$APP_DIR" pull -q --ff-only
old="$(cat "$APP_DIR/VERSION")"; IFS=. read -r ma mi pa <<<"$old"; new="$ma.$mi.$((pa+1))"
echo "$new" > "$APP_DIR/VERSION"
git -C "$APP_DIR" commit -q -am "release: $new"
git -C "$APP_DIR" push -q origin main
eventually 600 10 -- bash -c "curl -fsS --cacert ~/.kargo-lab/ca.crt $(url stage) | grep -q 'version=$new '"
pass "stage runs $new"
stage_at=$(date +%s)

# 3. prod is refused while the release soaks in stage
F="$(freight_for main "$new")"; assert_nonempty "$F" "freight for $new"
r="$(promote "$F")"
case "$r" in 2*) fail "prod promotion of $new accepted during the soak: $r";; esac
# Kargo answers 400 "Freight ... is not available to Stage prod" until the soak is met; step 4 shows the same
# request succeeding once it is, so the refusal is the soak and not something else.
assert_contains "$r" "is not available to Stage" "prod refused during soak: $r"
sleep 5; assert_eq "$prod_before" "$(body prod)" "prod unchanged during soak"

# 4. after the soak, the same request succeeds
wait_s=$(( stage_at + SOAK + 60 - $(date +%s) )); [ $wait_s -gt 0 ] && { echo "waiting ${wait_s}s for the soak"; sleep $wait_s; }
r="$(promote "$F")"
case "$r" in 2*) pass "prod promotion accepted after the soak";; *) fail "prod promotion after soak: $r";; esac
eventually 300 10 -- bash -c "curl -fsS --cacert ~/.kargo-lab/ca.crt $(url prod) | grep -q 'version=$new '"
pass "prod runs $new"

# 5. releases live on env branches; main never gets a Kargo commit
heads="$(git ls-remote --heads https://github.com/SRE-Pathway/kargo-gitops-lab.git 'env/local/homedepot/*' | awk '{print $2}' | sort | tr '\n' ' ')"
assert_eq "refs/heads/env/local/homedepot/dev refs/heads/env/local/homedepot/prod refs/heads/env/local/homedepot/stage " "$heads" "rendered branches exist"
git -C "$ROOT" fetch -q origin main
k="$(git -C "$ROOT" log origin/main --format='%an %ae' | grep -ci kargo || true)"
assert_eq "0" "$k" "main has no Kargo commits"
pass "LAB 04"

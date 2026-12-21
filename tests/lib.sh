#!/usr/bin/env bash
# Shared test helpers. Every assert prints PASS/FAIL; a FAIL exits 1.
set -uo pipefail

repo_root() { git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel; }
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*" >&2; exit 1; }

assert_eq()        { [ "$1" == "$2" ] && pass "$3" || fail "$3 (expected '$1', got '$2')"; }
assert_contains()  { [[ "$1" == *"$2"* ]] && pass "$3" || fail "$3 (missing '$2')"; }
assert_nonempty()  { [ -n "$1" ] && pass "$2" || fail "$2 (empty)"; }
assert_file()      { [ -f "$1" ] && pass "$2" || fail "$2 ($1 not found)"; }
assert_version_ge() { # <actual> <min> <msg>
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" == "$2" ] && pass "$3" || fail "$3 (have $1)"; }
assert_fails() { # <msg> -- <cmd...>
  local msg="$1"; shift; [ "$1" == "--" ] && shift
  if "$@" >/dev/null 2>&1; then fail "$msg (command succeeded)"; else pass "$msg"; fi; }

eventually() { # <timeout_s> <interval_s> -- <cmd...>
  local timeout="$1" interval="$2"; shift 2; [ "$1" == "--" ] && shift
  local end=$((SECONDS + timeout))
  until "$@" >/dev/null 2>&1; do
    [ $SECONDS -ge $end ] && { echo "TIMEOUT after ${timeout}s: $*" >&2; return 1; }
    sleep "$interval"
  done
}

LAB_CA="${LAB_CA:-$HOME/.kargo-lab/ca.crt}"
lab_curl() { curl --cacert "$LAB_CA" -fsS "$@"; }

DEX_URL="${DEX_URL:-https://dex.localtest.me}"
DEX_PASSWORD="${DEX_PASSWORD:-lab-password}"
get_token() { # <email> <client_id> [client_secret] -> id_token
  local args=(-d grant_type=password -d "username=$1" -d "password=$DEX_PASSWORD"
              -d "scope=openid email profile groups" -d "client_id=$2")
  [ -n "${3:-}" ] && args+=(-d "client_secret=$3")
  lab_curl -X POST "$DEX_URL/token" "${args[@]}" | jq -er .id_token
}

KARGO_URL="${KARGO_URL:-https://kargo.localtest.me}"
kargo_api() { # <token> <METHOD> <path under /v1beta1/> [json body]  (Kargo >= 1.12 REST API)
  local t="$1" m="$2" p="$3" body="${4:-}"
  local args=(-X "$m" -H "Authorization: Bearer $t" -H 'Content-Type: application/json')
  [ -n "$body" ] && args+=(-d "$body")
  lab_curl "${args[@]}" "$KARGO_URL/v1beta1/$p"
}

ARGOCD_URL="${ARGOCD_URL:-https://argocd.localtest.me}"
argocd_api() { # <token> <path> [curl args...]
  local t="$1" p="$2"; shift 2
  lab_curl -H "Authorization: Bearer $t" "$ARGOCD_URL/api/v1/$p" "$@"
}

# Sites: the same repo runs on several clusters. Each renders its own overlays and pushes its own branches.
LAB_SITES="local"
site_domain() { case "$1" in local) echo localtest.me;; gke) echo platform.arwest.dev;; *) return 1;; esac; }

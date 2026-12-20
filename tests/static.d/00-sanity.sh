#!/usr/bin/env bash
# Sanity: versions are pinned and kind is new enough for NetworkPolicy support.
source "$(dirname "$0")/../lib.sh"
ROOT="$(repo_root)"

assert_file "$ROOT/versions.env" "versions.env exists"
# shellcheck disable=SC1091
source "$ROOT/versions.env"
for v in KIND_NODE_IMAGE ARGOCD_CHART KARGO_CHART KARGO_CLI CERT_MANAGER_CHART ENVOY_GATEWAY_CHART DEX_CHART; do
  assert_nonempty "${!v:-}" "versions.env defines $v"
done

kind_ver="$(kind version | sed -E 's/^kind v([0-9]+\.[0-9]+).*/\1/')"
assert_version_ge "$kind_ver" "0.24" "kind >= 0.24 (kindnet NetworkPolicy)"

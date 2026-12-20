#!/usr/bin/env bash
# Lab 02: a published tag is multi-arch (Mac arm64 + GKE amd64) and carries a build timestamp
# (Kargo's NewestBuild strategy orders dev builds by it).
# Usage: TAG=0.1.0 make verify LAB=02     (defaults to 0.1.0 and the newest dev-* tag)
source "$(dirname "$0")/../../tests/lib.sh"
IMAGE=ghcr.io/sre-pathway/sample-app

check_tag() {
  local tag="$1" idx plats cfg created
  idx="$(docker buildx imagetools inspect --raw "$IMAGE:$tag" 2>/dev/null)" || fail "$IMAGE:$tag is not published (or not public)"
  plats="$(jq -r '[.manifests[].platform | select(.os!="unknown") | "\(.os)/\(.architecture)"] | sort | join(",")' <<<"$idx")"
  assert_eq "linux/amd64,linux/arm64" "$plats" "$tag is multi-arch"
  cfg="$(docker buildx imagetools inspect "$IMAGE:$tag" --format '{{json .Image}}' 2>/dev/null)"
  created="$(jq -r '(."linux/amd64" // .).config.Labels["org.opencontainers.image.created"] // empty' <<<"$cfg")"
  assert_nonempty "$created" "$tag has org.opencontainers.image.created label"
}

check_tag "${TAG:-0.1.0}"
if [ -z "${TAG:-}" ]; then
  dev="$(gh api /orgs/SRE-Pathway/packages/container/sample-app/versions --jq '[.[].metadata.container.tags[] | select(startswith("dev-"))][0]' 2>/dev/null)"
  assert_nonempty "$dev" "a dev-* build exists"
  check_tag "$dev"
fi

#!/usr/bin/env bash
# Deletes the local cluster. GitHub repos, GHCR images and ~/.kargo-lab are left alone (see labs/08-cleanup).
set -euo pipefail
source "$(dirname "$0")/../versions.env"
kind delete cluster --name "$CLUSTER_NAME"

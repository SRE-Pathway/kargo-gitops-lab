#!/usr/bin/env bash
# Checks the laptop is ready for the labs. Prints an install hint for anything missing.
set -uo pipefail
source "$(dirname "$0")/../versions.env"
ok=1
declare -A hint=(
  [kind]="brew install kind" [kubectl]="brew install kubectl" [helm]="brew install helm"
  [yq]="brew install yq" [jq]="brew install jq" [kubeconform]="brew install kubeconform"
  [gh]="brew install gh" [go]="brew install go" [docker]="install Docker Desktop"
  [argocd]="brew install argocd" [openssl]="brew install openssl"
  [kargo]="curl -fsSL -o ~/.local/bin/kargo https://github.com/akuity/kargo/releases/download/$KARGO_CLI/kargo-darwin-arm64 && chmod +x ~/.local/bin/kargo"
)
for t in "${!hint[@]}"; do
  command -v "$t" >/dev/null || { echo "MISSING $t -> ${hint[$t]}"; ok=0; }
done
mem=$(docker info --format '{{.MemTotal}}' 2>/dev/null || echo 0)
[ "$mem" -ge $((6*1024*1024*1024)) ] || { echo "Docker memory < 6 GiB (Docker Desktop > Settings > Resources)"; ok=0; }
if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME" && lsof -nP -iTCP:443 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "Port 443 is already in use; kind needs it for https://*.localtest.me"; ok=0
fi
[ $ok -eq 1 ] && echo "PREFLIGHT OK" || { echo "PREFLIGHT FAILED"; exit 1; }

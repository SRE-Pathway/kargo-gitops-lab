#!/usr/bin/env bash
# Gives Kargo Project <client> write access to the GitOps repo so it can push env/local/<client>/<env> branches.
# Usage: GITHUB_TOKEN=<fine-grained token: Contents read/write on kargo-gitops-lab only> scripts/kargo-git-secret.sh <client>
# The token only ever lives in the cluster Secret; nothing is written to disk or git.
set -euo pipefail
client="${1:?usage: GITHUB_TOKEN=... $0 <client>}"
: "${GITHUB_TOKEN:?set GITHUB_TOKEN to a fine-grained token with contents:write on kargo-gitops-lab only}"
kubectl get ns "$client" >/dev/null || { echo "namespace $client missing: apply clients/$client/kargo first" >&2; exit 1; }
kubectl -n "$client" create secret generic gitops-repo \
  --from-literal=repoURL=https://github.com/SRE-Pathway/kargo-gitops-lab.git \
  --from-literal=username=kargo \
  --from-file=password=<(printf '%s' "$GITHUB_TOKEN") \
  --dry-run=client -o yaml \
| kubectl label --local -f - kargo.akuity.io/cred-type=git -o yaml \
| kubectl apply -f -
echo "Secret $client/gitops-repo ready (label kargo.akuity.io/cred-type=git)"

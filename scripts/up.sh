#!/usr/bin/env bash
# Lab 01 bootstrap: kind -> lab CA -> CoreDNS rewrite -> Argo CD (Helm) -> root app. Safe to re-run.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env
scripts/preflight.sh
kind get clusters | grep -qx "$CLUSTER_NAME" || \
  kind create cluster --name "$CLUSTER_NAME" --image "$KIND_NODE_IMAGE" --config kind/cluster.yaml
kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null
scripts/lab-ca.sh
kubectl apply -f platform/coredns/coredns.yaml
kubectl -n kube-system rollout restart deployment coredns
kubectl -n kube-system rollout status deployment coredns --timeout=120s
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update argo >/dev/null
helm upgrade --install argocd argo/argo-cd --version "$ARGOCD_CHART" -n argocd \
  -f platform/argocd/values.yaml --wait --timeout 10m
kubectl apply -f platform/bootstrap/root.yaml
echo "Bootstrapped. Watch: kubectl get applications -n argocd -w"

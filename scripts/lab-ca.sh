#!/usr/bin/env bash
# Local CA for *.localtest.me. Key stays in ~/.kargo-lab (never committed).
# Creates: Secret cert-manager/lab-root-ca (CA for ClusterIssuer lab-ca) and ConfigMap lab-ca (ca.crt)
# in the namespaces whose pods call https://*.localtest.me.
set -euo pipefail
DIR="$HOME/.kargo-lab"; mkdir -p "$DIR"
if [ ! -f "$DIR/ca.key" ]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -sha256 \
    -keyout "$DIR/ca.key" -out "$DIR/ca.crt" -subj "/CN=kargo-lab local CA" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null
  echo "Created $DIR/ca.crt"
fi
for ns in cert-manager argocd kargo dex; do
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
done
kubectl label namespace argocd kargo dex platform=true --overwrite >/dev/null
kubectl -n cert-manager create secret tls lab-root-ca --cert="$DIR/ca.crt" --key="$DIR/ca.key" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
for ns in argocd kargo dex; do
  kubectl -n "$ns" create configmap lab-ca --from-file=ca.crt="$DIR/ca.crt" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
done
if ! security find-certificate -c "kargo-lab local CA" >/dev/null 2>&1; then
  echo "To trust the lab CA in your browser, run once:"
  echo "  sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain $DIR/ca.crt"
fi

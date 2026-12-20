#!/usr/bin/env bash
# Local CA for *.localtest.me. Key stays in ~/.kargo-lab (mode 600, never committed).
# Name-constrained: even if the key leaked, it cannot sign certificates for any other domain.
# Only the platform-owned gateway-config/tenant apps create Certificates; FDEs have no cert-manager rights.
# Creates: Secret cert-manager/lab-root-ca (CA for ClusterIssuer lab-ca) and ConfigMap lab-ca (ca.crt)
# in the namespaces whose pods call https://*.localtest.me.
set -euo pipefail
umask 077
DIR="$HOME/.kargo-lab"; mkdir -p "$DIR"
if [ ! -f "$DIR/ca.key" ]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -sha256 \
    -keyout "$DIR/ca.key" -out "$DIR/ca.crt" -subj "/CN=kargo-lab local CA" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" \
    -addext "nameConstraints=critical,permitted;DNS:localtest.me,permitted;DNS:.localtest.me" 2>/dev/null
  chmod 644 "$DIR/ca.crt"   # public part; the key stays 600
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
  echo "  security add-trusted-cert -r trustRoot -p ssl -k ~/Library/Keychains/login.keychain-db $DIR/ca.crt"
  echo "  (the CA can only sign *.localtest.me names, and is trusted for HTTPS in your login keychain only)"
fi

#!/usr/bin/env bash
# Onboard a client: copy clients/_template to clients/<client> (with its FDE) and give it three Gateway listeners.
# Push to main afterwards; the ApplicationSets create its tenant and env apps. Then run
#   GITHUB_TOKEN=... scripts/kargo-git-secret.sh <client>
set -euo pipefail
ROOT="${LAB_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
usage="usage: $0 <client> --fde <email>   (client: lowercase DNS label, e.g. acme)"
c="${1:?$usage}"; shift
fde=""
while [ $# -gt 0 ]; do case "$1" in --fde) fde="${2:-}"; shift 2;; *) echo "$usage" >&2; exit 1;; esac; done
[[ "$fde" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$ ]] || { echo "refusing: --fde <email> is required ($usage)" >&2; exit 1; }
# <client>-stage must stay a valid namespace and hostname label; keep it short.
[[ "$c" =~ ^[a-z]([a-z0-9-]{0,18}[a-z0-9])?$ ]] || { echo "refusing '$c': use a lowercase DNS label, max 20 chars" >&2; exit 1; }
[ -e "$ROOT/clients/$c" ] && { echo "refusing '$c': clients/$c already exists" >&2; exit 1; }
# The client name becomes a namespace, a Kargo Project and an Argo CD AppProject: never a system name,
# and never something that collides with an existing client's namespaces (<client>-<env>), either way round.
case "$c" in
  default|platform|kargo|argocd|dex|gateway|cert-manager|envoy-gateway-system|kube-*|local-path-storage|kargo-*|argocd-*)
    echo "refusing '$c': reserved name" >&2; exit 1;;
esac
for d in "$ROOT"/clients/*/; do
  o="$(basename "$d")"; [ "$o" == "_template" ] && continue
  for e in dev stage prod; do
    [ "$c" == "$o-$e" ] && { echo "refusing '$c': collides with namespace $o-$e" >&2; exit 1; }
    [ "$o" == "$c-$e" ] && { echo "refusing '$c': its namespace $c-$e is client $o" >&2; exit 1; }
  done
done
gw="$ROOT/platform/gateway/gateway.yaml"
yq -e ".spec.listeners[] | select(.name == \"client-$c-dev\")" "$gw" >/dev/null 2>&1 && { echo "refusing '$c': listener exists" >&2; exit 1; }

cp -R "$ROOT/clients/_template" "$ROOT/clients/$c"
C="$c" F="$fde" find "$ROOT/clients/$c" -type f -exec perl -pi -e 's/__CLIENT__/$ENV{C}/g; s/__FDE__/$ENV{F}/g' {} +

for e in dev stage prod; do
  C="$c" E="$e" yq -i '.spec.listeners += [{
      "name": "client-" + strenv(C) + "-" + strenv(E),
      "protocol": "HTTPS", "port": 443,
      "hostname": "*." + strenv(E) + "." + strenv(C) + ".localtest.me",
      "tls": {"certificateRefs": [{"name": "tls-" + strenv(C)}]},
      "allowedRoutes": {"namespaces": {"from": "Selector",
        "selector": {"matchLabels": {"tenant": strenv(C), "env": strenv(E)}}}}}]' "$gw"
done
echo "client $c created: clients/$c + listeners client-$c-{dev,stage,prod}"

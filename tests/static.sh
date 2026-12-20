#!/usr/bin/env bash
# Runs every static check: render all kustomizations, validate schemas, then tests/static.d/*.sh.
set -uo pipefail
cd "$(dirname "$0")/.."
fail=0

echo "== render + kubeconform =="
while IFS= read -r k; do
  dir="$(dirname "$k")"
  case "$dir" in ./clients/_template*|*/components/*) continue;; esac  # components only render inside an overlay
  if ! out="$(kubectl kustomize "$dir" 2>&1)"; then
    echo "FAIL render $dir: $out"; fail=1; continue
  fi
  if ! printf '%s\n' "$out" | kubeconform -strict -summary -ignore-missing-schemas \
        -schema-location default \
        -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
        - >/tmp/kc.$$ 2>&1; then
    echo "FAIL schema $dir"; cat /tmp/kc.$$; fail=1
  else
    echo "PASS $dir"
  fi
done < <(find . -name kustomization.yaml -not -path './.superpowers/*' | sort)
rm -f /tmp/kc.$$

echo "== static.d =="
for t in tests/static.d/*.sh; do
  echo "-- $t"
  bash "$t" || fail=1
done
[ "$fail" -eq 0 ] && echo "STATIC: ALL PASS" || { echo "STATIC: FAILED"; exit 1; }

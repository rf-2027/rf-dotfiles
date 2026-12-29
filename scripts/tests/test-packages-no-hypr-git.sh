#!/usr/bin/env bash
# Impide aquamarine-git y hypr*-git en el manifiesto: rompen omarchy-splashd.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PACKAGES_JSON="${PACKAGES_JSON:-$REPO_ROOT/.chezmoidata/packages.json}"

PASS_COUNT=0
FAIL_COUNT=0

assert_eq() {
  local expected="$1" actual="$2" msg="$3"
  if [[ "$expected" == "$actual" ]]; then
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '  [PASS] %s\n' "$msg"
  else
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '  [FAIL] %s (esperado=%q, actual=%q)\n' "$msg" "$expected" "$actual" >&2
  fi
}

finish() {
  printf '  %s passed, %s failed\n' "$PASS_COUNT" "$FAIL_COUNT"
  if [[ "$FAIL_COUNT" -ne 0 ]]; then
    exit 1
  fi
}

command -v jq >/dev/null || { echo "falta jq" >&2; exit 1; }

if [[ ! -f "$PACKAGES_JSON" ]]; then
  printf '  [FAIL] no existe el manifiesto %s\n' "$PACKAGES_JSON" >&2
  exit 1
fi

if ! jq empty "$PACKAGES_JSON" >/dev/null 2>&1; then
  printf '  [FAIL] packages.json no es JSON válido: %s\n' "$PACKAGES_JSON" >&2
  exit 1
fi

assert_eq "ok" "ok" "packages.json es JSON válido"

forbidden=()
while IFS= read -r pkg; do
  [[ -z "$pkg" ]] && continue
  if [[ "$pkg" == "aquamarine-git" || "$pkg" =~ ^hypr.*-git$ ]]; then
    forbidden+=("$pkg")
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '  [FAIL] %s rompe omarchy-splashd (symbol lookup error); no debe estar en el manifiesto\n' "$pkg" >&2
  fi
done < <(jq -r '.packages | to_entries[] | .value[]' "$PACKAGES_JSON")

if [[ "${#forbidden[@]}" -eq 0 ]]; then
  PASS_COUNT=$((PASS_COUNT + 1))
  printf '  [PASS] %s\n' "ningún aquamarine-git ni hypr*-git en el manifiesto"
fi

finish

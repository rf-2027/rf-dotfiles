#!/usr/bin/env bash
# ==============================================================================
# test-android-backup.sh — verifica el aprovisionamiento en chezmoi para backup
# inalámbrico de Android (packages.json y tailscaled hook).
# El binario rf-android-backup vive en el dúo robert-flo/aur-google-dev.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PACKAGES_JSON="$REPO_ROOT/.chezmoidata/packages.json"
TAILSCALE_HOOK="$REPO_ROOT/run_after_enable-tailscaled.sh.tmpl"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@" > /dev/null; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi jq; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

check "packages.json es JSON válido" jq empty "$PACKAGES_JSON"
for pkg in acl android-tools android-udev openssh rsync tailscale; do
  check "packages.json incluye $pkg en official" \
    jq -e --arg p "$pkg" '.packages.official | index($p) != null' "$PACKAGES_JSON"
done

check "hook tailscaled existe y es ejecutable" [ -x "$TAILSCALE_HOOK" ]
check "hook tailscaled no es run_onchange" [ -z "$(basename "$TAILSCALE_HOOK" | grep -F onchange || true)" ]
check "hook tailscaled sin rutas /home/ hardcodeadas" [ -z "$(grep -F '/home/' "$TAILSCALE_HOOK" || true)" ]

rendered="$WORK/enable-tailscaled.sh"
chezmoi execute-template --source="$REPO_ROOT" < "$TAILSCALE_HOOK" > "$rendered"
check "hook tailscaled renderiza sin placeholders" [ -z "$(grep -F '{{' "$rendered" || true)" ]
check "hook tailscaled sintaxis bash válida" bash -n "$rendered"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

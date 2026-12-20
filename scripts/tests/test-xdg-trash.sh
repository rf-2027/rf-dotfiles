#!/usr/bin/env bash
# ==============================================================================
# test-xdg-trash.sh — papelera XDG del montaje raíz para /z, /zt, /z-drive...
#
# Verifica en sandbox (SYSTEM_TRASH_ROOT temporal, sin tocar /):
# - run_after_00-xdg-trash.sh corre en cada apply (no run_onchange) y no tiene
#   rutas /home/<user> hardcodeadas.
# - Crea $root/.Trash-$uid con files/ e info/ en 0700 y dueño del usuario.
# - Es idempotente y repara permisos incorrectos.
# - Pasa bash -n y, si está, shellcheck.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/run_after_00-xdg-trash.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@" > /dev/null; then pass "$d"; else fail "$d"; fi; }

check "el script existe y es ejecutable" [ -x "$SCRIPT" ]
check "corre en cada apply, no solo cuando cambia el texto" \
  [ "$(basename "$SCRIPT")" = "run_after_00-xdg-trash.sh" ]
check "no es run_onchange" \
  [ -z "$(printf '%s' "$(basename "$SCRIPT")" | grep -F onchange || true)" ]
check "sin rutas /home/<user> hardcodeadas" \
  [ -z "$(grep -F '/home/' "$SCRIPT" || true)" ]
check "pasa bash -n" bash -n "$SCRIPT"
if command -v shellcheck >/dev/null 2>&1; then
  check "pasa shellcheck" shellcheck "$SCRIPT"
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
root="$WORK/root"
mkdir -p "$root"
trash="$root/.Trash-$(id -u)"

SYSTEM_TRASH_ROOT="$root" "$SCRIPT" > /dev/null
check "crea .Trash-<uid>" [ -d "$trash" ]
check "crea files/" [ -d "$trash/files" ]
check "crea info/" [ -d "$trash/info" ]
check "deja la papelera en 0700" [ "$(stat -c %a "$trash")" = 700 ]
check "deja files/ en 0700" [ "$(stat -c %a "$trash/files")" = 700 ]
check "deja info/ en 0700" [ "$(stat -c %a "$trash/info")" = 700 ]
check "el dueño es el usuario" [ "$(stat -c %u "$trash")" = "$(id -u)" ]

before="$(stat -c '%Y %a' "$trash" "$trash/files" "$trash/info")"
SYSTEM_TRASH_ROOT="$root" "$SCRIPT" > /dev/null
check "es idempotente" [ "$before" = "$(stat -c '%Y %a' "$trash" "$trash/files" "$trash/info")" ]

chmod 755 "$trash/files"
SYSTEM_TRASH_ROOT="$root" "$SCRIPT" > /dev/null
check "repara permisos incorrectos" [ "$(stat -c %a "$trash/files")" = 700 ]

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

#!/usr/bin/env bash
# ==============================================================================
# test-clavis-family-unified.sh — La familia Clavis es una sola fuente de verdad.
# niri, niri-classic y niri-test deben renderizar exactamente el mismo árbol de
# dotfiles (mismo HOME simulado), salvo el nombre de usuario en los scripts de
# sistema. niri-upstream queda fuera a propósito.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }

command -v chezmoi >/dev/null || { echo "falta chezmoi" >&2; exit 1; }

FAKE_HOME="$TMP_ROOT/home"
mkdir -p "$FAKE_HOME"

render_user() {
  local user="$1"
  local out="$TMP_ROOT/$user"
  mkdir -p "$out"
  if ! HOME="$FAKE_HOME" chezmoi archive --format tar --output "$TMP_ROOT/$user.tar" \
      -S "$REPO_ROOT" --override-data "{\"chezmoi\":{\"username\":\"$user\"}}" \
      >/dev/null 2>"$TMP_ROOT/$user.err"; then
    cat "$TMP_ROOT/$user.err" >&2
    return 1
  fi
  tar -xf "$TMP_ROOT/$user.tar" -C "$out"
}

# Drop-ins exclusivos del build congelado /opt/clavis-classic (PR #219):
# única excepción esperada entre niri y niri-classic.
CLASSIC_WIRING_FILES=(
  ".config/environment.d/10-clavis-classic.conf"
  ".config/systemd/user/clavis-shell.service.d/10-classic.conf"
)
CLASSIC_WIRING_TEMPLATES=(
  "dot_config/environment.d/10-clavis-classic.conf.tmpl"
  "dot_config/systemd/user/clavis-shell.service.d/10-classic.conf.tmpl"
)

# Normaliza solo el nombre de usuario en los scripts de sistema del nivel raíz,
# preservando REPO_ROOT por si el worktree contiene el nombre del usuario.
# El resto del árbol se compara byte a byte.
normalize_scripts() {
  local tree="$1" from="$2" to="$3"
  local sentinel="__RF_REPO_ROOT__"
  find "$tree" -maxdepth 1 -type f -name '*.sh' -print0 |
    while IFS= read -r -d '' file; do
      sed -i \
        -e "s|${REPO_ROOT}|${sentinel}|g" \
        -e "s|${from}|${to}|g" \
        -e "s|${sentinel}|${REPO_ROOT}|g" \
        "$file"
    done
}

strip_classic_wiring() {
  local tree="$1" rel
  for rel in "${CLASSIC_WIRING_FILES[@]}"; do
    rm -f "$tree/$rel"
  done
}

filter_allowed_templates() {
  local line rel allowed skip
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    rel="${line#"$REPO_ROOT"/}"
    rel="${rel%%:*}"
    skip=0
    for allowed in "${CLASSIC_WIRING_TEMPLATES[@]}"; do
      if [[ "$rel" == "$allowed" ]]; then
        skip=1
        break
      fi
    done
    if [[ "$skip" -eq 0 ]]; then
      printf '%s\n' "$line"
    fi
  done
}

for user in niri niri-classic niri-test; do
  if render_user "$user"; then
    pass "render de $user"
  else
    fail "render de $user"
    printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
    exit 1
  fi
done

normalize_scripts "$TMP_ROOT/niri-classic" "niri-classic" "niri"
strip_classic_wiring "$TMP_ROOT/niri-classic"
normalize_scripts "$TMP_ROOT/niri-test" "niri-test" "niri"

check_same() {
  local other="$1"
  local diff_out
  if diff_out="$(diff -r "$TMP_ROOT/niri" "$TMP_ROOT/$other" 2>&1)"; then
    pass "niri y $other renderizan el mismo árbol de dotfiles"
  else
    fail "niri y $other renderizan el mismo árbol de dotfiles"
    head -20 <<<"$diff_out" | sed 's/^/    /' >&2
  fi
}

check_same niri-classic
check_same niri-test

# Guarda estática: ningún template debe volver a enumerar usuarios niri a mano
# (salvo los drop-ins de wiring a /opt/clavis-classic).
enumerated="$(
  {
    grep -RIn --include='*.tmpl' -E '"niri-(classic|test)"|"sura"' "$REPO_ROOT" || true
    if [[ -d "$REPO_ROOT/.chezmoitemplates" ]]; then
      grep -RIn -E '"niri-(classic|test)"|"sura"' "$REPO_ROOT/.chezmoitemplates" || true
    fi
  } | filter_allowed_templates
)"
if [[ -z "$enumerated" ]]; then
  pass "ningún template enumera usuarios niri a mano"
else
  fail "ningún template enumera usuarios niri a mano"
  printf '%s\n' "$enumerated" | sed 's/^/    /' >&2
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[[ "$FAIL_COUNT" -eq 0 ]]

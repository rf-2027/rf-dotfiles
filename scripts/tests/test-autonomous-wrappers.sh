#!/usr/bin/env bash
# ==============================================================================
# test-autonomous-wrappers.sh — Verifica los wrappers de modo autónomo en
# dot_local/bin/ (p. ej. opencode-auto, grok-auto) y su entrega vía chezmoi.
# Sandboxes: no toca $HOME ni /z/rf-dotfiles ni la red.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi timeout; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

: > "$WORK/managed.toml"
mkdir -p "$WORK/dest"

managed_files() {
  CHEZMOI_PROFILE="$1" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/managed.toml" \
    --persistent-state="$WORK/managed.boltdb" \
    --include=files -p relative
}

profile_manages() {
  local profile="$1"
  local relpath="$2"
  managed_files "$profile" | grep -Fxq "$relpath"
}

profile_excludes() {
  local profile="$1"
  local relpath="$2"
  ! managed_files "$profile" | grep -Fxq "$relpath"
}

no_hardcoded_home() {
  local file="$1"
  [[ -f "$file" ]] && ! grep -Fq '/home/' "$file"
}

args_match() {
  local file="$1"
  shift
  local expected=("$@")
  local actual=()
  local item
  [[ -f "$file" ]] || return 1
  while IFS= read -r -d '' item; do
    actual+=("$item")
  done < "$file"
  [[ "${#actual[@]}" -eq "${#expected[@]}" ]] || return 1
  local i
  for ((i = 0; i < ${#expected[@]}; i++)); do
    [[ "${actual[$i]}" == "${expected[$i]}" ]] || return 1
  done
  return 0
}

call_count_is() {
  local file="$1"
  local expected_count="$2"
  local count=0
  [[ -f "$file" ]] || return 1
  while IFS= read -r _; do
    count=$((count + 1))
  done < "$file"
  [[ "$count" -eq "$expected_count" ]]
}

create_fake_target() {
  local path="$1"
  cat > "$path" << 'EOF'
#!/bin/bash
set -euo pipefail
if [[ -n "${CALLS_FILE:-}" ]]; then
  printf '1\n' >> "$CALLS_FILE"
fi
if [[ -n "${ARGS_FILE:-}" ]]; then
  : > "$ARGS_FILE"
  for arg in "$@"; do
    printf '%s\0' "$arg" >> "$ARGS_FILE"
  done
fi
exit "${FAKE_RC:-0}"
EOF
  chmod +x "$path"
}

# Aplicar una sola vez en sandbox aislado (sin tocar $HOME ni ejecutar scripts)
CHEZMOI_PROFILE="clavis" chezmoi apply \
  --source="$REPO_ROOT" \
  --destination="$WORK/dest" \
  --config="$WORK/managed.toml" \
  --persistent-state="$WORK/apply.boltdb" \
  --exclude=scripts \
  --force

test_wrapper() {
  local wrapper_name="$1"
  local target_bin="$2"
  shift 2
  local expected_flags=("$@")

  local wrapper="$REPO_ROOT/dot_local/bin/executable_$wrapper_name"
  local relpath=".local/bin/$wrapper_name"
  local sb
  sb="$(mktemp -d "$WORK/sb-$wrapper_name.XXXX")"
  mkdir -p "$sb/fakebin" "$sb/empty" "$sb/selfdir" "$sb/samedir" "$sb/realstore"

  # --- (a) Archivo fuente: existe, ejecutable, sin /home/, pasa shellcheck ---
  check "$wrapper_name existe y es ejecutable" [ -x "$wrapper" ]
  check "$wrapper_name no hardcodea /home/<user>" no_hardcoded_home "$wrapper"
  if command -v shellcheck >/dev/null 2>&1; then
    check "$wrapper_name pasa shellcheck" shellcheck "$wrapper"
  fi

  # --- (b) Perfiles chezmoi y despliegue aislado ---
  local profile
  for profile in clavis omarchy nyxuri; do
    check "$profile gestiona $relpath" profile_manages "$profile" "$relpath"
  done
  check "clavis-upstream excluye $relpath" profile_excludes clavis-upstream "$relpath"
  check "chezmoi apply instala $relpath como ejecutable" [ -x "$WORK/dest/$relpath" ]
  check "clavis no gestiona .local/bin/agent" \
    [ -z "$(managed_files clavis | grep -Fx '.local/bin/agent' || true)" ]
  check "clavis no gestiona .local/bin/grok" \
    [ -z "$(managed_files clavis | grep -Fx '.local/bin/grok' || true)" ]

  # --- (c) Binario falso en PATH temporal: flags, args, 0 args, exit code ---
  create_fake_target "$sb/fakebin/$target_bin"

  local rc=0
  rm -f "$sb/args.bin" "$sb/calls.log"
  if [[ -x "$wrapper" ]]; then
    PATH="$sb/fakebin" ARGS_FILE="$sb/args.bin" CALLS_FILE="$sb/calls.log" \
      "$wrapper" -c --model "gpt 5" "" "arg con espacios" >/dev/null 2>&1 || rc=$?
  else
    rc=1
  fi
  check "$wrapper_name con args termina con 0" [ "$rc" -eq 0 ]
  check "$wrapper_name pasa flag(s) y args en orden exacto (espacios y vacío)" \
    args_match "$sb/args.bin" "${expected_flags[@]}" -c --model "gpt 5" "" "arg con espacios"
  check "$wrapper_name invoca $target_bin exactamente una vez" \
    call_count_is "$sb/calls.log" 1

  rc=0
  rm -f "$sb/args.bin" "$sb/calls.log"
  if [[ -x "$wrapper" ]]; then
    PATH="$sb/fakebin" ARGS_FILE="$sb/args.bin" CALLS_FILE="$sb/calls.log" \
      "$wrapper" >/dev/null 2>&1 || rc=$?
  else
    rc=1
  fi
  check "$wrapper_name sin args termina con 0" [ "$rc" -eq 0 ]
  check "$wrapper_name sin args pasa solo flag(s) autónomos" \
    args_match "$sb/args.bin" "${expected_flags[@]}"

  rc=0
  rm -f "$sb/args.bin" "$sb/calls.log"
  if [[ -x "$wrapper" ]]; then
    PATH="$sb/fakebin" FAKE_RC=42 ARGS_FILE="$sb/args.bin" \
      "$wrapper" --version >/dev/null 2>&1 || rc=$?
  else
    rc=1
  fi
  check "$wrapper_name propaga código de salida de $target_bin" [ "$rc" -eq 42 ]

  # --- (d) Sin target en PATH (PATH mínimo vacío y PATH="") ---
  local err_msg=""
  rc=0
  if [[ -x "$wrapper" ]]; then
    err_msg="$(PATH="$sb/empty" "$wrapper" 2>&1 >/dev/null)" || rc=$?
  else
    rc=1
  fi
  check "$wrapper_name sin $target_bin en PATH mínimo sale con 127" [ "$rc" -eq 127 ]
  check "$wrapper_name sin $target_bin en PATH mínimo avisa en stderr" \
    grep -Fq "$target_bin" <<<"$err_msg"

  err_msg=""
  rc=0
  if [[ -x "$wrapper" ]]; then
    err_msg="$(PATH="" "$wrapper" 2>&1 >/dev/null)" || rc=$?
  else
    rc=1
  fi
  check "$wrapper_name con PATH vacío sale con 127" [ "$rc" -eq 127 ]
  check "$wrapper_name con PATH vacío avisa en stderr" \
    grep -Fq "$target_bin" <<<"$err_msg"

  # --- (e) Guardia contra auto-recursión ---
  # (e.1) Symlink target -> wrapper antes en PATH + binario real después en PATH
  if [[ -x "$wrapper" ]]; then
    ln -s "$wrapper" "$sb/selfdir/$target_bin"
  fi
  rc=0
  rm -f "$sb/args.bin" "$sb/calls.log"
  if [[ -x "$wrapper" ]]; then
    timeout 5 env PATH="$sb/selfdir:$sb/fakebin" ARGS_FILE="$sb/args.bin" CALLS_FILE="$sb/calls.log" \
      "$wrapper" "hola mundo" >/dev/null 2>&1 || rc=$?
  else
    rc=1
  fi
  check "$wrapper_name salta symlink a sí mismo y ejecuta $target_bin real" [ "$rc" -eq 0 ]
  check "$wrapper_name tras saltar auto-symlink ejecuta $target_bin exactamente una vez" \
    call_count_is "$sb/calls.log" 1
  check "$wrapper_name tras saltar auto-symlink pasa flag(s) y args" \
    args_match "$sb/args.bin" "${expected_flags[@]}" "hola mundo"

  # (e.2) Solo symlink target -> wrapper en PATH: falla sin bucle
  err_msg=""
  rc=0
  if [[ -x "$wrapper" ]]; then
    err_msg="$(timeout 5 env PATH="$sb/selfdir" "$wrapper" 2>&1 >/dev/null)" || rc=$?
  else
    rc=1
  fi
  check "$wrapper_name solo con auto-symlink sale con 127 (sin bucle)" [ "$rc" -eq 127 ]
  check "$wrapper_name solo con auto-symlink avisa en stderr" \
    grep -Fq "$target_bin" <<<"$err_msg"

  # --- (f) Symlink a binario real en el MISMO directorio que el wrapper ---
  create_fake_target "$sb/realstore/$target_bin"
  ln -s "$sb/realstore/$target_bin" "$sb/samedir/$target_bin"
  if [[ -x "$wrapper" ]]; then
    cp "$wrapper" "$sb/samedir/$wrapper_name"
    chmod +x "$sb/samedir/$wrapper_name"
  fi
  rc=0
  rm -f "$sb/args.bin" "$sb/calls.log"
  if [[ -x "$sb/samedir/$wrapper_name" ]]; then
    PATH="$sb/samedir" ARGS_FILE="$sb/args.bin" CALLS_FILE="$sb/calls.log" \
      "$sb/samedir/$wrapper_name" --flag "con espacio" >/dev/null 2>&1 || rc=$?
  else
    rc=1
  fi
  check "$wrapper_name ejecuta symlink a $target_bin real en su mismo directorio" [ "$rc" -eq 0 ]
  check "$wrapper_name en mismo directorio invoca $target_bin exactamente una vez" \
    call_count_is "$sb/calls.log" 1
  check "$wrapper_name en mismo directorio pasa flag(s) y args" \
    args_match "$sb/args.bin" "${expected_flags[@]}" --flag "con espacio"
}

check "symlink_agent ya no está en la fuente" [ ! -e "$REPO_ROOT/dot_local/bin/symlink_agent" ]

# El CLI real de Droid vive en ~/.local/bin/droid y se autoactualiza: nunca versionar
# dot_local/bin/executable_droid o se pisaría. El wrapper es droid-auto.
for profile in clavis omarchy nyxuri clavis-upstream; do
  check "$profile no gestiona .local/bin/droid (CLI real intacto)" \
    profile_excludes "$profile" ".local/bin/droid"
done

test_wrapper "opencode-auto" "opencode" --auto
test_wrapper "grok-auto" "grok" --permission-mode bypassPermissions
test_wrapper "droid-auto" "droid" exec -m custom:subq-savant-latest --skip-permissions-unsafe

# --- Alias droid -> wrapper droid-auto en bash, fish y zsh -------------------
# shellcheck disable=SC2016 # $HOME es literal en la plantilla versionada
DROID_ALIAS='alias droid="$HOME/.local/bin/droid-auto"'
BASHRC_TMPL="$REPO_ROOT/dot_bashrc.tmpl"
ZSH_TOOLS="$REPO_ROOT/dot_config/zsh/conf.d/tools.zsh"
FISH_CONFS=(
  "$REPO_ROOT/dot_config/fish/conf.d/agy.fish"
  "$REPO_ROOT/dot_config/fish/conf.d/rf-common.fish"
)

check "dot_bashrc.tmpl define alias droid al wrapper droid-auto" \
  grep -Fq "$DROID_ALIAS" "$BASHRC_TMPL"
check "dot_config/zsh/conf.d/tools.zsh define alias droid al wrapper droid-auto" \
  grep -Fq "$DROID_ALIAS" "$ZSH_TOOLS"
if command -v fish >/dev/null 2>&1; then
  mkdir -p "$WORK/alias-home"
  for fish_conf in "${FISH_CONFS[@]}"; do
    # shellcheck disable=SC2016 # $argv lo expande fish
    fish_alias="$(env -i HOME="$WORK/alias-home" PATH="/usr/bin:/bin" \
      fish --no-config -c 'source "$argv[1]"; functions droid' -- "$fish_conf" 2>/dev/null || true)"
    check "fish ($(basename "$fish_conf")) define alias droid al wrapper droid-auto" \
      grep -Fq "alias droid=$WORK/alias-home/.local/bin/droid-auto" <<<"$fish_alias"
  done
else
  for fish_conf in "${FISH_CONFS[@]}"; do
    check "fish ($(basename "$fish_conf")) define alias droid al wrapper droid-auto" \
      grep -Fq "$DROID_ALIAS" "$fish_conf"
  done
fi

check "AGENTS.md documenta dot_local/bin/executable_droid-auto" \
  grep -Fq 'dot_local/bin/executable_droid-auto' "$REPO_ROOT/AGENTS.md"
check "AGENTS.md documenta --skip-permissions-unsafe" \
  grep -Fq -- '--skip-permissions-unsafe' "$REPO_ROOT/AGENTS.md"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

#!/usr/bin/env bash
# ==============================================================================
# test-kaku-board-store.sh — Propagación de OPENBOARD_STORE multi-usuario (#223).
#
# Verifica el comportamiento observable vía chezmoi y ejecución real en sandbox
# (sin tocar $HOME ni /etc):
# - dot_config/environment.d/90-kaku-board.conf fija OPENBOARD_STORE.
# - run_onchange_after_kaku-board-store.sh.tmpl instala
#   /etc/environment.d/90-kaku-board.conf de forma idempotente (patrón t3code),
#   respeta modo sin sudo (sale 0 salvo RF_APPLY_FULL=1) y pasa shellcheck.
# - Bash (dot_bashrc.tmpl), fish (rf-common.fish) y ~/.zshenv (dot_zshenv)
#   exportan OPENBOARD_STORE=/z/kaku-board/OpenBoard.sqlite; clavis-upstream
#   queda limpio sin exportarlo.
# - Matriz de los 4 perfiles (clavis, omarchy, nyxuri, clavis-upstream).
# - AGENTS.md documenta el bloque de KakuBoard MCP y OPENBOARD_STORE.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENV_FILE="$REPO_ROOT/dot_config/environment.d/90-kaku-board.conf"
SYS_SCRIPT="$REPO_ROOT/run_onchange_after_kaku-board-store.sh.tmpl"
ZSHENV_FILE="$REPO_ROOT/dot_zshenv"
FISH_COMMON="$REPO_ROOT/dot_config/fish/conf.d/rf-common.fish"
BASHRC_TMPL="$REPO_ROOT/dot_bashrc.tmpl"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"
EXPECTED_STORE="/z/kaku-board/OpenBoard.sqlite"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi bash; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
: > "$WORK/chezmoi.toml"

# --- Guardas estáticas y sintaxis ----------------------------------------------
check "90-kaku-board.conf existe" [ -f "$ENV_FILE" ]
check "90-kaku-board.conf fija OPENBOARD_STORE" \
  grep -Fxq "OPENBOARD_STORE=$EXPECTED_STORE" "$ENV_FILE"
check "90-kaku-board.conf sin rutas /home/<user>" \
  [ -z "$(grep -F '/home/' "$ENV_FILE" 2>/dev/null || true)" ]

check "run_onchange_after_kaku-board-store.sh.tmpl existe y es ejecutable" [ -x "$SYS_SCRIPT" ]
check "script de sistema sin rutas /home/<user>" \
  [ -z "$(grep -F '/home/' "$SYS_SCRIPT" 2>/dev/null || true)" ]

if [ -f "$SYS_SCRIPT" ]; then
  chezmoi execute-template --source="$REPO_ROOT" < "$SYS_SCRIPT" > "$WORK/sys-hook.sh"
  chmod +x "$WORK/sys-hook.sh"
  check "script de sistema renderiza sin placeholders" [ -z "$(grep -F '{{' "$WORK/sys-hook.sh" || true)" ]
  check "script de sistema inicia con shebang bash" [ "$(head -n 1 "$WORK/sys-hook.sh")" = '#!/usr/bin/env bash' ]
  check "script de sistema pasa bash -n" bash -n "$WORK/sys-hook.sh"
  if command -v shellcheck >/dev/null 2>&1; then
    check "script de sistema pasa shellcheck" shellcheck "$WORK/sys-hook.sh"
  fi
else
  fail "script de sistema renderiza sin placeholders"
fi

check "dot_zshenv existe" [ -f "$ZSHENV_FILE" ]
check "dot_zshenv sin rutas /home/<user>" \
  [ -z "$(grep -F '/home/' "$ZSHENV_FILE" 2>/dev/null || true)" ]

# --- Matriz de los 4 perfiles --------------------------------------------------
dump_managed() {
  local profile="$1"
  local kind="$2"
  local dest="$3"
  CHEZMOI_PROFILE="$profile" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/chezmoi.toml" \
    --persistent-state="$WORK/state.boltdb" \
    --include="$kind" -p relative > "$dest"
}

assert_has_line() { grep -Fxq "$2" "$1"; }
assert_no_line() { ! grep -Fxq "$2" "$1"; }

for profile in clavis omarchy nyxuri clavis-upstream; do
  dump_managed "$profile" files "$WORK/files-$profile.txt"
  dump_managed "$profile" scripts "$WORK/scripts-$profile.txt"
  check "chezmoi lista archivos gestionados en $profile" [ "$(wc -l < "$WORK/files-$profile.txt")" -gt 10 ]
done

# clavis: todos los artefactos
check "clavis gestiona .config/environment.d/90-kaku-board.conf" \
  assert_has_line "$WORK/files-clavis.txt" '.config/environment.d/90-kaku-board.conf'
check "clavis gestiona .zshenv" assert_has_line "$WORK/files-clavis.txt" '.zshenv'
check "clavis gestiona .config/fish/conf.d/rf-common.fish" \
  assert_has_line "$WORK/files-clavis.txt" '.config/fish/conf.d/rf-common.fish'
check "clavis incluye script configure-agent-mcps.sh" \
  assert_has_line "$WORK/scripts-clavis.txt" 'configure-agent-mcps.sh'
check "clavis incluye script kaku-board-store.sh" \
  assert_has_line "$WORK/scripts-clavis.txt" 'kaku-board-store.sh'

# omarchy: sin .config/environment.d, con sistema + shells + mcp
check "omarchy excluye .config/environment.d/90-kaku-board.conf" \
  assert_no_line "$WORK/files-omarchy.txt" '.config/environment.d/90-kaku-board.conf'
check "omarchy gestiona .zshenv" assert_has_line "$WORK/files-omarchy.txt" '.zshenv'
check "omarchy gestiona .config/fish/conf.d/rf-common.fish" \
  assert_has_line "$WORK/files-omarchy.txt" '.config/fish/conf.d/rf-common.fish'
check "omarchy incluye script configure-agent-mcps.sh" \
  assert_has_line "$WORK/scripts-omarchy.txt" 'configure-agent-mcps.sh'
check "omarchy incluye script kaku-board-store.sh" \
  assert_has_line "$WORK/scripts-omarchy.txt" 'kaku-board-store.sh'

# nyxuri: sin .config/environment.d ni fish, con sistema + .zshenv + mcp
check "nyxuri excluye .config/environment.d/90-kaku-board.conf" \
  assert_no_line "$WORK/files-nyxuri.txt" '.config/environment.d/90-kaku-board.conf'
check "nyxuri excluye .config/fish/conf.d/rf-common.fish" \
  assert_no_line "$WORK/files-nyxuri.txt" '.config/fish/conf.d/rf-common.fish'
check "nyxuri gestiona .zshenv" assert_has_line "$WORK/files-nyxuri.txt" '.zshenv'
check "nyxuri incluye script configure-agent-mcps.sh" \
  assert_has_line "$WORK/scripts-nyxuri.txt" 'configure-agent-mcps.sh'
check "nyxuri incluye script kaku-board-store.sh" \
  assert_has_line "$WORK/scripts-nyxuri.txt" 'kaku-board-store.sh'

# clavis-upstream: todo excluido
check "clavis-upstream excluye .config/environment.d/90-kaku-board.conf" \
  assert_no_line "$WORK/files-clavis-upstream.txt" '.config/environment.d/90-kaku-board.conf'
check "clavis-upstream excluye .zshenv" \
  assert_no_line "$WORK/files-clavis-upstream.txt" '.zshenv'
check "clavis-upstream excluye .config/fish/conf.d/rf-common.fish" \
  assert_no_line "$WORK/files-clavis-upstream.txt" '.config/fish/conf.d/rf-common.fish'
check "clavis-upstream excluye script configure-agent-mcps.sh" \
  assert_no_line "$WORK/scripts-clavis-upstream.txt" 'configure-agent-mcps.sh'
check "clavis-upstream excluye script kaku-board-store.sh" \
  assert_no_line "$WORK/scripts-clavis-upstream.txt" 'kaku-board-store.sh'

# --- Script de sistema: convergencia, idempotencia y manejo de sudo ------------
if [ -x "$WORK/sys-hook.sh" ]; then
  mkdir -p "$WORK/bin" "$WORK/etc"
  REAL_INSTALL="$(command -v install)"

  cat > "$WORK/bin/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-n" && "${2:-}" == "true" ]]; then exit "${FAKE_SUDO_OK:-0}"; fi
if [[ "${1:-}" == "-n" ]]; then exit 1; fi
exec "$@"
EOF

  cat > "$WORK/bin/install" <<EOF
#!/usr/bin/env bash
printf 'install %s\n' "\$*" >> "\$FAKE_INSTALL_LOG"
exec "$REAL_INSTALL" "\$@"
EOF
  chmod +x "$WORK/bin/sudo" "$WORK/bin/install"

  TARGET_ENV="$WORK/etc/environment.d/90-kaku-board.conf"

  run_sys_hook() {
    PATH="$WORK/bin:$PATH" \
      KAKU_BOARD_ENV_FILE="$TARGET_ENV" \
      FAKE_INSTALL_LOG="$WORK/install.log" \
      FAKE_SUDO_OK="${FAKE_SUDO_OK:-0}" \
      RF_APPLY_FULL="${RF_APPLY_FULL:-0}" \
      bash "$WORK/sys-hook.sh"
  }

  run_sys_hook_quiet() { run_sys_hook >/dev/null; }

  # 1. Primer apply crea el archivo con contenido y permisos exactos
  : > "$WORK/install.log"
  check "primer apply del hook de sistema converge" run_sys_hook_quiet
  check "hook crea 90-kaku-board.conf con OPENBOARD_STORE exacto" \
    [ "$(cat "$TARGET_ENV" 2>/dev/null)" = "OPENBOARD_STORE=$EXPECTED_STORE" ]
  check "90-kaku-board.conf queda con modo 644" \
    [ "$(stat -c '%a' "$TARGET_ENV" 2>/dev/null)" = "644" ]
  check "directorio environment.d queda con modo 755" \
    [ "$(stat -c '%a' "$(dirname "$TARGET_ENV")" 2>/dev/null)" = "755" ]

  # 2. Segundo apply es idempotente (no reescribe el archivo)
  : > "$WORK/install.log"
  second_out="$(run_sys_hook)"
  check "segundo apply reporta que ya estaba" grep -Fq "ya estaba" <<< "$second_out"
  check "segundo apply no vuelve a escribir 90-kaku-board.conf" \
    [ -z "$(grep -F 'install -m 644' "$WORK/install.log" || true)" ]

  # 3. Deriva local se reconverge
  printf 'OPENBOARD_STORE=/tmp/stale.sqlite\n' > "$TARGET_ENV"
  : > "$WORK/install.log"
  check "re-apply corrige deriva en 90-kaku-board.conf" run_sys_hook_quiet
  check "tras reconverger contiene el valor canónico" \
    [ "$(cat "$TARGET_ENV")" = "OPENBOARD_STORE=$EXPECTED_STORE" ]

  # 4. Sin sudo y sin RF_APPLY_FULL: sale con 0 y no toca disco
  rm -rf "$WORK/etc/environment.d"
  : > "$WORK/install.log"
  run_sys_hook_no_sudo() { FAKE_SUDO_OK=1 RF_APPLY_FULL=0 run_sys_hook >/dev/null; }
  check "sin sudo (RF_APPLY_FULL=0) sale con 0" run_sys_hook_no_sudo
  check "sin sudo (RF_APPLY_FULL=0) no crea archivo" [ ! -e "$TARGET_ENV" ]

  # 5. Sin sudo y RF_APPLY_FULL=1: falla con código distinto de 0
  if FAKE_SUDO_OK=1 RF_APPLY_FULL=1 run_sys_hook >/dev/null 2>&1; then
    fail "apply completo sin sudo (RF_APPLY_FULL=1) debe fallar"
  else
    pass "apply completo sin sudo (RF_APPLY_FULL=1) falla"
  fi
  check "apply completo sin sudo no crea archivo" [ ! -e "$TARGET_ENV" ]
fi

# --- Shells: bash, fish y ~/.zshenv exportan OPENBOARD_STORE -------------------
render_bashrc() {
  local user="$1"
  local profile="$2"
  local out="$3"
  CHEZMOI_PROFILE="$profile" chezmoi execute-template \
    --source="$REPO_ROOT" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$WORK/fakehome\"}}" \
    < "$BASHRC_TMPL" > "$out"
}

probe_bash_store() {
  local rc_file="$1"
  # shellcheck disable=SC2016
  env -i HOME="$WORK/fakehome" PATH="/usr/bin:/bin" \
    bash -c 'source "$1" >/dev/null 2>&1; printf "%s" "${OPENBOARD_STORE:-}"' _ "$rc_file"
}

mkdir -p "$WORK/fakehome"
for pair in "niri:clavis" "rollo:omarchy" "nyxuri:nyxuri"; do
  user="${pair%%:*}"
  profile="${pair##*:}"
  rc="$WORK/bashrc-$profile"
  render_bashrc "$user" "$profile" "$rc"
  val="$(probe_bash_store "$rc")"
  check "bash ($profile) exporta OPENBOARD_STORE" [ "$val" = "$EXPECTED_STORE" ]
done

rc_up="$WORK/bashrc-upstream"
render_bashrc "niri-upstream" "clavis-upstream" "$rc_up"
val_up="$(probe_bash_store "$rc_up")"
check "bash (clavis-upstream) no exporta OPENBOARD_STORE" [ -z "$val_up" ]

if command -v fish >/dev/null 2>&1; then
  # shellcheck disable=SC2016
  val_fish="$(env -i HOME="$WORK/fakehome" PATH="/usr/bin:/bin" fish --no-config -c 'source "$argv[1]"; printf "%s" "$OPENBOARD_STORE"' -- "$FISH_COMMON")"
  check "fish (rf-common.fish) exporta OPENBOARD_STORE" [ "$val_fish" = "$EXPECTED_STORE" ]
else
  check "fish (rf-common.fish) define OPENBOARD_STORE" \
    grep -Fxq "set -gx OPENBOARD_STORE $EXPECTED_STORE" "$FISH_COMMON"
fi

if [ -f "$ZSHENV_FILE" ]; then
  if command -v zsh >/dev/null 2>&1; then
    # shellcheck disable=SC2016
    val_zsh="$(env -i HOME="$WORK/fakehome" PATH="/usr/bin:/bin" zsh -f -c 'source "$1"; printf "%s" "${OPENBOARD_STORE:-}"' _ "$ZSHENV_FILE")"
    check "zsh (~/.zshenv) exporta OPENBOARD_STORE" [ "$val_zsh" = "$EXPECTED_STORE" ]
    # shellcheck disable=SC2016
    val_zdot="$(env -i HOME="$WORK/fakehome" PATH="/usr/bin:/bin" zsh -f -c 'source "$1"; printf "%s" "${OPENBOARD_STORE:-}"' _ "$REPO_ROOT/dot_config/zsh/dot_zshenv")"
    check "zsh (ZDOTDIR/.zshenv) exporta OPENBOARD_STORE" [ "$val_zdot" = "$EXPECTED_STORE" ]
  else
    check "dot_zshenv exporta OPENBOARD_STORE" \
      grep -Fxq "export OPENBOARD_STORE=$EXPECTED_STORE" "$ZSHENV_FILE"
    check "dot_config/zsh/dot_zshenv exporta OPENBOARD_STORE" \
      grep -Fxq "export OPENBOARD_STORE=$EXPECTED_STORE" "$REPO_ROOT/dot_config/zsh/dot_zshenv"
  fi
else
  fail "zsh (~/.zshenv) exporta OPENBOARD_STORE"
fi

# --- Documentación en AGENTS.md ------------------------------------------------
check "AGENTS.md documenta mcp-servers.json" grep -Fq 'mcp-servers.json' "$AGENTS_DOC"
check "AGENTS.md documenta 90-kaku-board.conf" grep -Fq '90-kaku-board.conf' "$AGENTS_DOC"
check "AGENTS.md documenta run_onchange_after_kaku-board-store.sh.tmpl" \
  grep -Fq 'run_onchange_after_kaku-board-store.sh.tmpl' "$AGENTS_DOC"
check "AGENTS.md documenta OPENBOARD_STORE" grep -Fq 'OPENBOARD_STORE' "$AGENTS_DOC"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

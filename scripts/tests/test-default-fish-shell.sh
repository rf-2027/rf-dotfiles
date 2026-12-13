#!/usr/bin/env bash
# ==============================================================================
# test-default-fish-shell.sh — verifica dot_bash_profile, dot_bashrc.tmpl,
# Ghostty y Kitty por prefijo de familia (niri* y nyxuri*), exclusión estricta
# de otros perfiles, y comportamiento real en PTY sobre un HOME vacío sin
# /etc/skel.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BASH_PROFILE_SRC="$REPO_ROOT/dot_bash_profile"
BASHRC_TMPL="$REPO_ROOT/dot_bashrc.tmpl"
GHOSTTY_TMPL="$REPO_ROOT/dot_config/ghostty/config.tmpl"
KITTY_CONF_TMPL="$REPO_ROOT/dot_config/kitty/kitty.conf.tmpl"
KITTY_ROBERT_TMPL="$REPO_ROOT/dot_config/kitty/robert.conf.tmpl"
KITTY_CUR_THEME_TMPL="$REPO_ROOT/dot_config/kitty/current-theme.conf.tmpl"
KITTY_THEME_TMPL="$REPO_ROOT/dot_config/kitty/theme.conf.tmpl"
RF_COMMON_FISH="$REPO_ROOT/dot_config/fish/conf.d/rf-common.fish"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }

check_cmd() {
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    pass "$desc"
  else
    fail "$desc"
  fi
}

check_contains() {
  local desc="$1" needle="$2" haystack="$3"
  if grep -qF -- "$needle" <<<"$haystack"; then
    pass "$desc"
  else
    fail "$desc"
  fi
}

check_not_contains() {
  local desc="$1" needle="$2" haystack="$3"
  if ! grep -qF -- "$needle" <<<"$haystack"; then
    pass "$desc"
  else
    fail "$desc"
  fi
}

check_line() {
  local desc="$1" line="$2" haystack="$3"
  if grep -qxF -- "$line" <<<"$haystack"; then
    pass "$desc"
  else
    fail "$desc"
  fi
}

check_not_regex() {
  local desc="$1" pattern="$2" haystack="$3"
  if ! grep -qE -- "$pattern" <<<"$haystack"; then
    pass "$desc"
  else
    fail "$desc"
  fi
}

check_bash_syntax() {
  local desc="$1" content="$2"
  if bash -n <<<"$content" >/dev/null 2>&1; then
    pass "$desc"
  else
    fail "$desc"
  fi
}

for tool in chezmoi fish python3 bash ps; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

CHEZMOI_BIN="$(command -v chezmoi)"
FISH_BIN="$(command -v fish)"
PYTHON_BIN="$(command -v python3)"

render_for_user() {
  local tmpl="$1" user="$2"
  "$CHEZMOI_BIN" execute-template --source="$REPO_ROOT" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"/tmp/$user\"}}" \
    < "$tmpl"
}

render_without_fish() {
  local tmpl="$1" user="$2"
  PATH="/nonexistent" "$CHEZMOI_BIN" execute-template --source="$REPO_ROOT" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"/tmp/$user\"}}" \
    < "$tmpl"
}

TMP_ROOT="$(mktemp -d /tmp/test-default-fish-shell.XXXXXX)"
trap 'rm -rf "$TMP_ROOT"' EXIT

apply_empty_home() {
  local user="$1" dest="$2"
  mkdir -p "$dest"
  "$CHEZMOI_BIN" apply \
    --source="$REPO_ROOT" \
    --destination="$dest" \
    --exclude=scripts \
    --no-tty \
    --force \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$dest\"}}" \
    --persistent-state="$dest/.chezmoistate.boltdb"
}

# Helper PTY real: ejecuta comandos dentro de una sesión interactiva con TTY
# controladora y devuelve la salida completa.
# Uso: run_pty_session <home> <user> <path> <no_fish> <cmds> [bash_flag]
run_pty_session() {
  local home_dir="$1" user="$2" path_val="$3" no_fish_val="$4" cmds="$5" bash_flag="${6:--li}"
  env -i \
    HOME="$home_dir" \
    USER="$user" \
    LOGNAME="$user" \
    PATH="$path_val" \
    TERM="dumb" \
    RF_LOGIN_MARKER="from-login-env" \
    ${no_fish_val:+NO_FISH="$no_fish_val"} \
    "$PYTHON_BIN" -c '
import fcntl, os, pty, select, subprocess, sys, termios, time

cmds = sys.argv[1]
bash_flag = sys.argv[2]
master, slave = pty.openpty()

def setup():
    os.setsid()
    fcntl.ioctl(slave, termios.TIOCSCTTY, 0)

proc = subprocess.Popen(
    ["bash", bash_flag],
    stdin=slave,
    stdout=slave,
    stderr=slave,
    preexec_fn=setup,
    close_fds=True,
)
os.close(slave)

out = bytearray()
def drain(timeout):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        rem = max(0.05, end - time.monotonic())
        r, _, _ = select.select([master], [], [], min(0.2, rem))
        if not r:
            if proc.poll() is not None:
                break
            continue
        try:
            chunk = os.read(master, 4096)
            if not chunk:
                break
            out.extend(chunk)
        except OSError:
            break

# Espera breve para que la shell (bash o fish) inicialice el prompt
drain(0.8)
for line in cmds.splitlines():
    os.write(master, (line + "\n").encode("utf-8"))
    drain(0.6)

# Espera salida ordenada del proceso
deadline = time.monotonic() + 5.0
while proc.poll() is None and time.monotonic() < deadline:
    drain(0.3)

if proc.poll() is None:
    proc.terminate()
    try:
        proc.wait(timeout=2)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()

os.close(master)
sys.stdout.write(out.decode("utf-8", "replace"))
' "$cmds" "$bash_flag"
}

PROBE_PY="$TMP_ROOT/probe.py"
cat > "$PROBE_PY" <<'PY'
import os
import subprocess

ppid = os.getppid()
comm = subprocess.check_output(
    ["ps", "--no-header", "-p", str(ppid), "-o", "comm="],
    text=True,
).strip()
print(
    f"PROBE_SHELL={comm}"
    f" PROBE_ANDROID={os.environ.get('ANDROID_HOME', 'UNSET')}"
    f" PROBE_MARKER={os.environ.get('RF_LOGIN_MARKER', 'UNSET')}"
    f" PROBE_T3={os.environ.get('T3CODE_TELEMETRY_ENABLED', 'UNSET')}"
    f" PROBE_NPM={os.environ.get('NPM_CONFIG_PREFIX', 'UNSET')}"
)
PY
PROBE_CMD="$PYTHON_BIN $PROBE_PY"

# --- 1. Archivos base y reglas estáticas -------------------------------------
check_cmd "dot_bash_profile existe" test -f "$BASH_PROFILE_SRC"
check_cmd "dot_bash_profile sintaxis bash válida" bash -n "$BASH_PROFILE_SRC"
check_not_contains "dot_bash_profile sin rutas /home/ hardcodeadas" "/home/" "$(cat "$BASH_PROFILE_SRC")"
check_cmd "dot_config/ghostty/config.tmpl existe" test -f "$GHOSTTY_TMPL"
check_cmd "dot_config/ghostty/config (sin .tmpl) fue eliminado" test ! -e "$REPO_ROOT/dot_config/ghostty/config"
check_not_contains "ghostty template sin rutas /home/ hardcodeadas" "/home/" "$(cat "$GHOSTTY_TMPL")"
check_not_contains "kitty kitty.conf.tmpl sin rutas /home/ hardcodeadas" "/home/" "$(cat "$KITTY_CONF_TMPL")"
check_not_contains "kitty robert.conf.tmpl sin rutas /home/ hardcodeadas" "/home/" "$(cat "$KITTY_ROBERT_TMPL")"
check_not_contains "kitty current-theme.conf.tmpl sin rutas /home/ hardcodeadas" "/home/" "$(cat "$KITTY_CUR_THEME_TMPL")"
check_not_contains "kitty theme.conf.tmpl sin rutas /home/ hardcodeadas" "/home/" "$(cat "$KITTY_THEME_TMPL")"
check_not_contains "dot_bashrc.tmpl sin rutas /home/ hardcodeadas" "/home/" "$(cat "$BASHRC_TMPL")"
# shellcheck disable=SC2016
check_contains "rf-common.fish incluye shims de mise" '$HOME/.local/share/mise/shims' "$(cat "$RF_COMMON_FISH")"
check_contains "npm-prefix.fish exporta NPM_CONFIG_PREFIX" 'set -gx NPM_CONFIG_PREFIX $HOME/.npm-global' "$(cat "$REPO_ROOT/dot_config/fish/conf.d/npm-prefix.fish.tmpl")"
check_contains "bashrc exporta NPM_CONFIG_PREFIX" 'export NPM_CONFIG_PREFIX="$HOME/.npm-global"' "$(cat "$BASHRC_TMPL")"
check_contains "npmrc fija prefix en el home" 'prefix={{ .chezmoi.homeDir }}/.npm-global' "$(cat "$REPO_ROOT/dot_npmrc.tmpl")"
check_not_contains "npmrc sin rutas /home/ hardcodeadas" "/home/" "$(cat "$REPO_ROOT/dot_npmrc.tmpl")"
check_cmd "rf-common.fish sintaxis válida en fish" fish -n "$RF_COMMON_FISH"

# --- 2. Renderizado para familias niri* y nyxuri* ----------------------------
FISH_USERS=(
  niri
  niri-classic
  niri-upstream
  niri-test
  niri-futuro
  nyxuri
  nyxuri-test
  nyxuri-legacy
  nyxuri-futuro
)

for u in "${FISH_USERS[@]}"; do
  bp_out="$(render_for_user "$BASH_PROFILE_SRC" "$u")"
  b_out="$(render_for_user "$BASHRC_TMPL" "$u")"
  g_out="$(render_for_user "$GHOSTTY_TMPL" "$u")"
  kc_out="$(render_for_user "$KITTY_CONF_TMPL" "$u")"
  kr_out="$(render_for_user "$KITTY_ROBERT_TMPL" "$u")"

  check_contains "bash_profile ($u): delega en ~/.bashrc" '[[ -f ~/.bashrc ]] && . ~/.bashrc' "$bp_out"
  check_not_contains "bash_profile ($u): sin placeholders" '{{' "$bp_out"

  check_not_contains "bashrc ($u): sin placeholders" '{{' "$b_out"
  check_bash_syntax "bashrc ($u): sintaxis bash válida" "$b_out"
  # shellcheck disable=SC2016
  check_contains "bashrc ($u): incluye exec fish seguro" 'exec fish $LOGIN_OPTION' "$b_out"

  if [ "$u" = "niri-upstream" ]; then
    check_not_contains "bashrc (niri-upstream): no mezcla env-bootstrap de Omarchy" 'omarchy/default/bash/env-bootstrap' "$b_out"
    check_not_contains "bashrc (niri-upstream): no mezcla default/bash/envs de Omarchy" 'default/bash/envs' "$b_out"
    check_not_contains "bashrc (niri-upstream): no mezcla default/bash/rc de Omarchy" 'default/bash/rc' "$b_out"
  else
    check_contains "bashrc ($u): carga default/bash/envs antes de exec fish" 'default/bash/envs' "$b_out"
  fi

  check_line "ghostty ($u): fija command = $FISH_BIN" "command = $FISH_BIN" "$g_out"
  check_not_contains "ghostty ($u): sin placeholders" '{{' "$g_out"

  check_contains "kitty.conf ($u): incluye robert.conf" 'include robert.conf' "$kc_out"
  check_not_contains "kitty.conf ($u): sin placeholders" '{{' "$kc_out"
  check_line "kitty robert.conf ($u): fija shell $FISH_BIN" "shell $FISH_BIN" "$kr_out"
  check_not_contains "kitty robert.conf ($u): sin placeholders" '{{' "$kr_out"
done

# Fallback sin binario fish en PATH para Ghostty y Kitty
for u in niri nyxuri-futuro; do
  g_nofish="$(render_without_fish "$GHOSTTY_TMPL" "$u")"
  kr_nofish="$(render_without_fish "$KITTY_ROBERT_TMPL" "$u")"
  check_not_regex "ghostty ($u sin fish en PATH): omite command =" '^command =' "$g_nofish"
  check_not_regex "kitty ($u sin fish en PATH): omite shell " '^shell ' "$kr_nofish"
done

# --- 3. Exclusión estricta fuera de niri* y nyxuri* --------------------------
EXCLUDED_USERS=(
  rollo
  omarchy
  omarchy-test
  alexsh
  hyde
  guest
  sandbox
)

for u in "${EXCLUDED_USERS[@]}"; do
  bp_out="$(render_for_user "$BASH_PROFILE_SRC" "$u")"
  b_out="$(render_for_user "$BASHRC_TMPL" "$u")"
  g_out="$(render_for_user "$GHOSTTY_TMPL" "$u")"
  kc_out="$(render_for_user "$KITTY_CONF_TMPL" "$u")"
  kr_out="$(render_for_user "$KITTY_ROBERT_TMPL" "$u")"

  check_contains "bash_profile ($u): delega en ~/.bashrc" '[[ -f ~/.bashrc ]] && . ~/.bashrc' "$bp_out"
  check_not_contains "bashrc ($u): sin placeholders" '{{' "$b_out"
  check_bash_syntax "bashrc ($u): sintaxis bash válida" "$b_out"
  check_not_contains "bashrc ($u): no incluye exec fish" 'exec fish' "$b_out"
  check_not_regex "ghostty ($u): no fuerza command = fish" '^command =' "$g_out"
  check_not_regex "kitty.conf ($u): no fuerza shell" '^shell ' "$kc_out"
  check_not_regex "kitty robert.conf ($u): no fuerza shell" '^shell ' "$kr_out"
done

# --- 4. Pruebas reales con PTY sobre HOME temporal vacío (sin /etc/skel) -----
# 4a. Perfiles niri* y nyxuri* aterrizan en fish heredando entorno
for u in niri-test niri-upstream nyxuri-test nyxuri-futuro; do
  h="$TMP_ROOT/home-$u"
  apply_empty_home "$u" "$h"
  check_cmd "PTY ($u): ~/.bash_profile desplegado en HOME vacío" test -f "$h/.bash_profile"
  check_cmd "PTY ($u): ~/.bashrc desplegado en HOME vacío" test -f "$h/.bashrc"

  pty_out="$(run_pty_session "$h" "$u" "$PATH" "" "$PROBE_CMD"$'\n'"exit")"
  check_contains "PTY ($u): bash -li aterriza en fish" "PROBE_SHELL=fish" "$pty_out"
  check_contains "PTY ($u): fish hereda ANDROID_HOME desde ~/.bashrc" "PROBE_ANDROID=/opt/android-sdk" "$pty_out"
  check_contains "PTY ($u): fish hereda entorno de login (RF_LOGIN_MARKER)" "PROBE_MARKER=from-login-env" "$pty_out"
  check_contains "PTY ($u): fish hereda T3CODE_TELEMETRY_ENABLED=false" "PROBE_T3=false" "$pty_out"
  check_contains "PTY ($u): fish hereda NPM_CONFIG_PREFIX" "PROBE_NPM=$h/.npm-global" "$pty_out"
done

# 4b. Escapes en nyxuri-test (NO_FISH=1, bash desde fish, bash -c, sin fish en PATH)
NYX_HOME="$TMP_ROOT/home-nyxuri-test"

out_nofish_env="$(run_pty_session "$NYX_HOME" "nyxuri-test" "$PATH" "1" "$PROBE_CMD"$'\n'"exit")"
check_contains "PTY escape NO_FISH=1 (nyxuri-test): permanece en bash" "PROBE_SHELL=bash" "$out_nofish_env"
check_contains "PTY escape NO_FISH=1 (nyxuri-test): carga ~/.bashrc" "PROBE_ANDROID=/opt/android-sdk" "$out_nofish_env"

out_subshell="$(run_pty_session "$NYX_HOME" "nyxuri-test" "$PATH" "" "bash"$'\n'"$PROBE_CMD"$'\n'"exit"$'\n'"exit")"
check_contains "PTY escape bash-desde-fish (nyxuri-test): subshell permanece en bash sin bucle" "PROBE_SHELL=bash" "$out_subshell"

out_bash_c="$(env -i HOME="$NYX_HOME" USER="nyxuri-test" PATH="$PATH" bash -lc "$PROBE_CMD")"
check_contains "Escape bash -lc no interactivo (nyxuri-test): permanece en bash" "PROBE_SHELL=bash" "$out_bash_c"
check_contains "Escape bash -lc no interactivo (nyxuri-test): NPM_CONFIG_PREFIX" "PROBE_NPM=$NYX_HOME/.npm-global" "$out_bash_c"

out_bash_ic="$(env -i HOME="$NYX_HOME" USER="nyxuri-test" PATH="$PATH" bash -ic "$PROBE_CMD" 2>/dev/null)"
check_contains "Escape bash -ic (BASH_EXECUTION_STRING, nyxuri-test): permanece en bash" "PROBE_SHELL=bash" "$out_bash_ic"

# Escape cuando el binario fish no está disponible en PATH (bash -i evita que
# /etc/profile vuelva a inyectar /usr/bin en el PATH aislado de la prueba)
BIN_NO_FISH="$TMP_ROOT/bin-no-fish"
mkdir -p "$BIN_NO_FISH"
for cmd in bash ps python3 env ls grep cat tr sed awk head tail id mkdir rm uname dirname basename readlink tput stty dircolors wc cut sort; do
  if p="$(command -v "$cmd" 2>/dev/null)"; then
    ln -sf "$p" "$BIN_NO_FISH/$cmd"
  fi
done
out_missing_fish="$(run_pty_session "$NYX_HOME" "nyxuri-test" "$BIN_NO_FISH" "" "$PROBE_CMD"$'\n'"exit" "-i")"
check_contains "PTY escape sin binario fish (nyxuri-test): permanece en bash" "PROBE_SHELL=bash" "$out_missing_fish"
check_contains "PTY escape sin binario fish (nyxuri-test): carga ~/.bashrc" "PROBE_ANDROID=/opt/android-sdk" "$out_missing_fish"

# 4c. Perfil excluido omarchy-test en HOME vacío sin /etc/skel
OMARCHY_HOME="$TMP_ROOT/home-omarchy-test"
apply_empty_home "omarchy-test" "$OMARCHY_HOME"
check_cmd "PTY (omarchy-test): ~/.bash_profile desplegado en HOME vacío" test -f "$OMARCHY_HOME/.bash_profile"
check_cmd "PTY (omarchy-test): ~/.bashrc desplegado en HOME vacío" test -f "$OMARCHY_HOME/.bashrc"

out_omarchy="$(run_pty_session "$OMARCHY_HOME" "omarchy-test" "$PATH" "" "$PROBE_CMD"$'\n'"exit")"
check_contains "PTY (omarchy-test): bash -li permanece en bash" "PROBE_SHELL=bash" "$out_omarchy"
check_contains "PTY (omarchy-test): carga ~/.bashrc vía ~/.bash_profile (ANDROID_HOME)" "PROBE_ANDROID=/opt/android-sdk" "$out_omarchy"
check_contains "PTY (omarchy-test): carga ~/.bashrc vía ~/.bash_profile (T3CODE)" "PROBE_T3=false" "$out_omarchy"
check_contains "PTY (omarchy-test): carga NPM_CONFIG_PREFIX desde ~/.bashrc" "PROBE_NPM=$OMARCHY_HOME/.npm-global" "$out_omarchy"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

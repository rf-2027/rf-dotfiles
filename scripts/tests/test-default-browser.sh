#!/usr/bin/env bash
# ==============================================================================
# test-default-browser.sh — Google Chrome como navegador por defecto en rf-dotfiles.
#
# Verifica en sandbox (sin tocar $HOME ni /etc):
# - dot_config/mimeapps.list usa google-chrome.desktop para HTTP/HTTPS/HTML/XML
#   y no deja referencias a zen.desktop.
# - dot_local/bin/executable_niri-dotfiles-postinstall fija google-chrome.desktop.
# - dot_config/environment.d/10-default-browser.conf fija BROWSER=google-chrome-stable.
# - run_onchange_after_default-browser.sh.tmpl converge
#   /etc/environment.d/10-default-browser.conf de forma idempotente, refresca la
#   sesión viva, respeta modo sin sudo (sale 0 salvo RF_APPLY_FULL=1) y pasa shellcheck.
# - Bash (dot_bashrc.tmpl), fish (rf-common.fish) y zsh (dot_zshenv / ZDOTDIR)
#   exportan BROWSER=google-chrome-stable; clavis-upstream queda limpio.
# - Matriz de los 4 perfiles (clavis, omarchy, nyxuri, clavis-upstream).
# - AGENTS.md documenta el bloque.
# El overlay ~/.local/share/applications/google-chrome.desktop (etiquetas +
# MimeType about/unknown para xdg-settings) se cubre en test-browser-launchers.sh.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MIMEAPPS="$REPO_ROOT/dot_config/mimeapps.list"
POSTINSTALL="$REPO_ROOT/dot_local/bin/executable_niri-dotfiles-postinstall"
ENV_FILE="$REPO_ROOT/dot_config/environment.d/10-default-browser.conf"
SYS_SCRIPT="$REPO_ROOT/run_onchange_after_default-browser.sh.tmpl"
ZSHENV_FILE="$REPO_ROOT/dot_zshenv"
ZDOT_ZSHENV="$REPO_ROOT/dot_config/zsh/dot_zshenv"
FISH_COMMON="$REPO_ROOT/dot_config/fish/conf.d/rf-common.fish"
BASHRC_TMPL="$REPO_ROOT/dot_bashrc.tmpl"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"
EXPECTED_BROWSER="google-chrome-stable"
EXPECTED_DESKTOP="google-chrome.desktop"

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

# --- Guardas en mimeapps.list y postinstall ------------------------------------
check "mimeapps.list existe" [ -f "$MIMEAPPS" ]
check "mimeapps.list sin referencias a zen.desktop" \
  [ -z "$(grep -F 'zen.desktop' "$MIMEAPPS" 2>/dev/null || true)" ]
for key in text/html text/xml application/xhtml+xml x-scheme-handler/http x-scheme-handler/https; do
  check "mimeapps.list fija $key=$EXPECTED_DESKTOP" \
    grep -Fxq "$key=$EXPECTED_DESKTOP" "$MIMEAPPS"
done
check "mimeapps.list conserva handlers de grok-bot" \
  grep -Fxq "x-scheme-handler/grokbot=grok-bot.desktop" "$MIMEAPPS"

check "postinstall fija xdg-settings con $EXPECTED_DESKTOP" \
  grep -Fq "xdg-settings set default-web-browser $EXPECTED_DESKTOP" "$POSTINSTALL"
check "postinstall fija xdg-mime con $EXPECTED_DESKTOP" \
  grep -Fq "xdg-mime default $EXPECTED_DESKTOP" "$POSTINSTALL"
check "postinstall sin zen.desktop" \
  [ -z "$(grep -F 'zen.desktop' "$POSTINSTALL" 2>/dev/null || true)" ]

# --- environment.d y script de sistema -----------------------------------------
check "10-default-browser.conf existe" [ -f "$ENV_FILE" ]
check "10-default-browser.conf fija BROWSER=$EXPECTED_BROWSER" \
  grep -Fxq "BROWSER=$EXPECTED_BROWSER" "$ENV_FILE"
check "10-default-browser.conf sin rutas /home/<user>" \
  [ -z "$(grep -F '/home/' "$ENV_FILE" 2>/dev/null || true)" ]

check "run_onchange_after_default-browser.sh.tmpl existe y es ejecutable" [ -x "$SYS_SCRIPT" ]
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
done

# clavis: todo
check "clavis gestiona .config/mimeapps.list" \
  assert_has_line "$WORK/files-clavis.txt" '.config/mimeapps.list'
check "clavis gestiona .config/environment.d/10-default-browser.conf" \
  assert_has_line "$WORK/files-clavis.txt" '.config/environment.d/10-default-browser.conf'
check "clavis incluye script default-browser.sh" \
  assert_has_line "$WORK/scripts-clavis.txt" 'default-browser.sh'

# omarchy y nyxuri: mimeapps + script de sistema, sin .config/environment.d
for profile in omarchy nyxuri; do
  check "$profile gestiona .config/mimeapps.list" \
    assert_has_line "$WORK/files-$profile.txt" '.config/mimeapps.list'
  check "$profile excluye .config/environment.d/10-default-browser.conf" \
    assert_no_line "$WORK/files-$profile.txt" '.config/environment.d/10-default-browser.conf'
  check "$profile incluye script default-browser.sh" \
    assert_has_line "$WORK/scripts-$profile.txt" 'default-browser.sh'
done

# clavis-upstream: todo excluido
check "clavis-upstream excluye .config/mimeapps.list" \
  assert_no_line "$WORK/files-clavis-upstream.txt" '.config/mimeapps.list'
check "clavis-upstream excluye .config/environment.d/10-default-browser.conf" \
  assert_no_line "$WORK/files-clavis-upstream.txt" '.config/environment.d/10-default-browser.conf'
check "clavis-upstream excluye script default-browser.sh" \
  assert_no_line "$WORK/scripts-clavis-upstream.txt" 'default-browser.sh'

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

  cat > "$WORK/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$FAKE_SESSION_LOG"
exit 0
EOF

  cat > "$WORK/bin/dbus-update-activation-environment" <<'EOF'
#!/usr/bin/env bash
printf 'dbus-update-activation-environment %s\n' "$*" >> "$FAKE_SESSION_LOG"
exit 0
EOF

  chmod +x "$WORK/bin/sudo" "$WORK/bin/install" "$WORK/bin/systemctl" "$WORK/bin/dbus-update-activation-environment"

  TARGET_ENV="$WORK/etc/environment.d/10-default-browser.conf"

  run_sys_hook() {
    PATH="$WORK/bin:$PATH" \
      DEFAULT_BROWSER_ENV_FILE="$TARGET_ENV" \
      DBUS_SESSION_BUS_ADDRESS="unix:path=$WORK/fake-bus" \
      FAKE_INSTALL_LOG="$WORK/install.log" \
      FAKE_SESSION_LOG="$WORK/session.log" \
      FAKE_SUDO_OK="${FAKE_SUDO_OK:-0}" \
      RF_APPLY_FULL="${RF_APPLY_FULL:-0}" \
      bash "$WORK/sys-hook.sh"
  }

  run_sys_hook_quiet() { run_sys_hook >/dev/null; }

  # 1. Primer apply crea el archivo y actualiza sesión viva
  : > "$WORK/install.log"
  : > "$WORK/session.log"
  check "primer apply del hook de sistema converge" run_sys_hook_quiet
  check "hook crea 10-default-browser.conf con BROWSER exacto" \
    [ "$(cat "$TARGET_ENV" 2>/dev/null)" = "BROWSER=$EXPECTED_BROWSER" ]
  check "10-default-browser.conf queda con modo 644" \
    [ "$(stat -c '%a' "$TARGET_ENV" 2>/dev/null)" = "644" ]
  check "hook actualiza systemctl --user set-environment" \
    grep -Fq "systemctl --user set-environment BROWSER=$EXPECTED_BROWSER" "$WORK/session.log"
  check "hook actualiza dbus-update-activation-environment" \
    grep -Fq "dbus-update-activation-environment --systemd BROWSER=$EXPECTED_BROWSER" "$WORK/session.log"

  # 2. Segundo apply es idempotente
  : > "$WORK/install.log"
  second_out="$(run_sys_hook)"
  check "segundo apply reporta que ya estaba" grep -Fq "ya estaba" <<< "$second_out"
  check "segundo apply no vuelve a escribir 10-default-browser.conf" \
    [ -z "$(grep -F 'install -m 644' "$WORK/install.log" || true)" ]

  # 3. Deriva local (zen-browser) se reconverge
  printf 'BROWSER=zen-browser\n' > "$TARGET_ENV"
  check "re-apply corrige deriva en 10-default-browser.conf" run_sys_hook_quiet
  check "tras reconverger contiene BROWSER=$EXPECTED_BROWSER" \
    [ "$(cat "$TARGET_ENV")" = "BROWSER=$EXPECTED_BROWSER" ]

  # 4. Sin sudo y sin RF_APPLY_FULL: sale con 0 y no toca disco
  rm -rf "$WORK/etc/environment.d"
  run_sys_hook_no_sudo() { FAKE_SUDO_OK=1 RF_APPLY_FULL=0 run_sys_hook >/dev/null; }
  check "sin sudo (RF_APPLY_FULL=0) sale con 0" run_sys_hook_no_sudo
  check "sin sudo (RF_APPLY_FULL=0) no crea archivo" [ ! -e "$TARGET_ENV" ]

  # 5. Sin sudo y RF_APPLY_FULL=1: falla
  if FAKE_SUDO_OK=1 RF_APPLY_FULL=1 run_sys_hook >/dev/null 2>&1; then
    fail "apply completo sin sudo (RF_APPLY_FULL=1) debe fallar"
  else
    pass "apply completo sin sudo (RF_APPLY_FULL=1) falla"
  fi
fi

# --- Shells: bash, fish y zsh exportan BROWSER=google-chrome-stable ------------
render_bashrc() {
  local user="$1"
  local profile="$2"
  local out="$3"
  CHEZMOI_PROFILE="$profile" chezmoi execute-template \
    --source="$REPO_ROOT" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$WORK/fakehome\"}}" \
    < "$BASHRC_TMPL" > "$out"
}

probe_bash_browser() {
  local rc_file="$1"
  # shellcheck disable=SC2016
  env -i HOME="$WORK/fakehome" PATH="/usr/bin:/bin" \
    bash -c 'source "$1" >/dev/null 2>&1; printf "%s" "${BROWSER:-}"' _ "$rc_file"
}

mkdir -p "$WORK/fakehome"
for pair in "niri:clavis" "rollo:omarchy" "nyxuri:nyxuri"; do
  user="${pair%%:*}"
  profile="${pair##*:}"
  rc="$WORK/bashrc-$profile"
  render_bashrc "$user" "$profile" "$rc"
  val="$(probe_bash_browser "$rc")"
  check "bash ($profile) exporta BROWSER=$EXPECTED_BROWSER" [ "$val" = "$EXPECTED_BROWSER" ]
done

rc_up="$WORK/bashrc-upstream"
render_bashrc "niri-upstream" "clavis-upstream" "$rc_up"
val_up="$(probe_bash_browser "$rc_up")"
check "bash (clavis-upstream) no exporta BROWSER" [ -z "$val_up" ]

if command -v fish >/dev/null 2>&1; then
  # shellcheck disable=SC2016
  val_fish="$(env -i HOME="$WORK/fakehome" PATH="/usr/bin:/bin" fish --no-config -c 'source "$argv[1]"; printf "%s" "$BROWSER"' -- "$FISH_COMMON")"
  check "fish (rf-common.fish) exporta BROWSER=$EXPECTED_BROWSER" [ "$val_fish" = "$EXPECTED_BROWSER" ]
else
  check "fish (rf-common.fish) define BROWSER" \
    grep -Fxq "set -gx BROWSER $EXPECTED_BROWSER" "$FISH_COMMON"
fi

if command -v zsh >/dev/null 2>&1; then
  # shellcheck disable=SC2016
  val_zsh="$(env -i HOME="$WORK/fakehome" PATH="/usr/bin:/bin" zsh -f -c 'source "$1"; printf "%s" "${BROWSER:-}"' _ "$ZSHENV_FILE")"
  check "zsh (~/.zshenv) exporta BROWSER=$EXPECTED_BROWSER" [ "$val_zsh" = "$EXPECTED_BROWSER" ]
  # shellcheck disable=SC2016
  val_zdot="$(env -i HOME="$WORK/fakehome" PATH="/usr/bin:/bin" zsh -f -c 'source "$1"; printf "%s" "${BROWSER:-}"' _ "$ZDOT_ZSHENV")"
  check "zsh (ZDOTDIR/.zshenv) exporta BROWSER=$EXPECTED_BROWSER" [ "$val_zdot" = "$EXPECTED_BROWSER" ]
else
  check "dot_zshenv exporta BROWSER" grep -Fxq "export BROWSER=$EXPECTED_BROWSER" "$ZSHENV_FILE"
  check "dot_config/zsh/dot_zshenv exporta BROWSER" grep -Fxq "export BROWSER=$EXPECTED_BROWSER" "$ZDOT_ZSHENV"
fi

# --- Documentación en AGENTS.md ------------------------------------------------
check "AGENTS.md documenta 10-default-browser.conf" grep -Fq '10-default-browser.conf' "$AGENTS_DOC"
check "AGENTS.md documenta run_onchange_after_default-browser.sh.tmpl" \
  grep -Fq 'run_onchange_after_default-browser.sh.tmpl' "$AGENTS_DOC"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

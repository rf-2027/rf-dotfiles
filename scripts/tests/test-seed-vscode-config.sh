#!/usr/bin/env bash
# ==============================================================================
# test-seed-vscode-config.sh — Sembrado idempotente de la config de VS Code
# desde cursor-config vía run_after_seed-vscode-config.sh.tmpl.
#
# Verifica comportamiento observable en sandbox (nunca toca niri ni niri-classic):
# - Guardas estáticas: ejecutable, sin /home/<usuario>, bash -n, shellcheck.
# - Usuarios que no aplican (guest, sandbox) salen con 0 sin hacer nada.
# - Siembra en un HOME sin config e invoca el instalador con la URL del repo.
# - El marcador se escribe solo con el instalador en 0.
# - Un segundo apply no vuelve a invocar el instalador.
# - Usa el clon local con `git pull --ff-only`; si falta, `ravn-wt clone`.
# - Fallo de pull o clon: sin marcador y avisa.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK_TMPL="$REPO_ROOT/run_after_seed-vscode-config.sh.tmpl"
REPO_URL="https://github.com/robert-flo/cursor-config.git"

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

# --- Guardas estáticas y sintaxis ----------------------------------------------
check "run_after_seed-vscode-config.sh.tmpl existe y es ejecutable" [ -x "$HOOK_TMPL" ]
check "hook sin rutas /home/<usuario>" \
  [ -z "$(grep -F '/home/' "$HOOK_TMPL" 2>/dev/null || true)" ]

if [ -f "$HOOK_TMPL" ]; then
  chezmoi execute-template --source="$REPO_ROOT" \
    --override-data '{"chezmoi":{"username":"niri","homeDir":"/tmp/fakehome"}}' \
    < "$HOOK_TMPL" > "$WORK/hook.sh"
  chmod +x "$WORK/hook.sh"
  check "hook renderiza sin placeholders" [ -z "$(grep -F '{{' "$WORK/hook.sh" || true)" ]
  check "hook inicia con shebang bash" [ "$(head -n 1 "$WORK/hook.sh")" = '#!/usr/bin/env bash' ]
  check "hook pasa bash -n" bash -n "$WORK/hook.sh"
  if command -v shellcheck >/dev/null 2>&1; then
    check "hook pasa shellcheck" shellcheck "$WORK/hook.sh"
  fi

  for excluded_user in guest sandbox; do
    chezmoi execute-template --source="$REPO_ROOT" \
      --override-data "{\"chezmoi\":{\"username\":\"$excluded_user\",\"homeDir\":\"/tmp/fakehome\"}}" \
      < "$HOOK_TMPL" > "$WORK/hook-$excluded_user.sh"
    check "hook para $excluded_user pasa bash -n" bash -n "$WORK/hook-$excluded_user.sh"
    check "hook para $excluded_user sale inmediatamente con exit 0" \
      grep -Fxq 'exit 0' "$WORK/hook-$excluded_user.sh"
  done
else
  fail "hook renderiza sin placeholders"
fi

# --- Ejecución real en sandbox -------------------------------------------------
if [ -x "$WORK/hook.sh" ]; then
  HOME_DIR="$WORK/home"
  CLONE_DIR="$WORK/cursor-config/main"
  TEMPLATE_REPO="$WORK/template-repo"
  CALL_LOG="$WORK/calls.log"

  mkdir -p "$WORK/bin" "$CLONE_DIR/.git" "$TEMPLATE_REPO"

  # Instalador de cursor-config simulado: registra HOME y argumentos, crea la
  # configuración en el HOME real de la corrida y puede fallar a pedido.
  cat > "$TEMPLATE_REPO/install_vscode_config.sh" <<'EOF'
#!/usr/bin/env bash
printf 'installer HOME=%s args=%s\n' "$HOME" "$*" >> "${FAKE_CALL_LOG}"
if [[ "${FAKE_INSTALLER_FAIL:-0}" == "1" ]]; then
  echo "instalador: fallo simulado" >&2
  exit 1
fi
mkdir -p "$HOME/.config/Code/User"
printf '{"editor.fontSize": 13}\n' > "$HOME/.config/Code/User/settings.json"
printf '[{"key":"ctrl+k","command":"workbench.action.files.openFile"}]\n' \
  > "$HOME/.config/Code/User/keybindings.json"
EOF
  chmod +x "$TEMPLATE_REPO/install_vscode_config.sh"
  cp "$TEMPLATE_REPO/install_vscode_config.sh" "$CLONE_DIR/"

  cat > "$WORK/bin/git" <<'EOF'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >> "${FAKE_CALL_LOG}"
if [[ "${FAKE_GIT_FAIL:-0}" == "1" ]]; then
  echo "git: fallo simulado" >&2
  exit 1
fi
exit 0
EOF

  cat > "$WORK/bin/ravn-wt" <<'EOF'
#!/usr/bin/env bash
printf 'ravn-wt %s\n' "$*" >> "${FAKE_CALL_LOG}"
if [[ "${FAKE_WT_FAIL:-0}" == "1" ]]; then
  echo "ravn-wt: fallo simulado" >&2
  exit 1
fi
mkdir -p "${FAKE_CLONE_DIR}/.git"
cp "${FAKE_TEMPLATE_REPO}/install_vscode_config.sh" "${FAKE_CLONE_DIR}/"
chmod +x "${FAKE_CLONE_DIR}/install_vscode_config.sh"
EOF
  chmod +x "$WORK/bin/git" "$WORK/bin/ravn-wt"

  run_hook() {
    HOME="$HOME_DIR" \
      PATH="$WORK/bin:$PATH" \
      FAKE_CALL_LOG="$CALL_LOG" \
      FAKE_CLONE_DIR="$CLONE_DIR" \
      FAKE_TEMPLATE_REPO="$TEMPLATE_REPO" \
      FAKE_INSTALLER_FAIL="${FAKE_INSTALLER_FAIL:-0}" \
      FAKE_GIT_FAIL="${FAKE_GIT_FAIL:-0}" \
      FAKE_WT_FAIL="${FAKE_WT_FAIL:-0}" \
      VSCODE_SEED_CLONE_DIR="$CLONE_DIR" \
      VSCODE_SEED_REPO_URL="$REPO_URL" \
      RF_APPLY_FULL="${RF_APPLY_FULL:-0}" \
      bash "$WORK/hook.sh"
  }

  reset_home() {
    rm -rf "$HOME_DIR"
    mkdir -p "$HOME_DIR"
    : > "$CALL_LOG"
  }

  MARKER="$HOME_DIR/.local/state/rf-dotfiles/seed-vscode.done"

  # 1. HOME sin config -> siembra e invoca el instalador con la URL
  reset_home
  if run_hook >/dev/null; then
    pass "caso 1: siembra un HOME sin config"
  else
    fail "caso 1: siembra un HOME sin config"
  fi
  check "caso 1: invocó el instalador con la URL del repo" \
    grep -Fq "installer HOME=$HOME_DIR args=$REPO_URL" "$CALL_LOG"
  check "caso 1: dejó settings.json" \
    grep -Fq 'editor.fontSize' "$HOME_DIR/.config/Code/User/settings.json"
  check "caso 1: dejó keybindings.json" [ -s "$HOME_DIR/.config/Code/User/keybindings.json" ]
  check "caso 1: escribió el marcador" [ -f "$MARKER" ]
  check "caso 1: usó el clon local con git pull --ff-only" \
    grep -Fq "git -C $CLONE_DIR pull --ff-only" "$CALL_LOG"
  check "caso 1: no clonó con ravn-wt" bash -c "! grep -Fq 'ravn-wt' '$CALL_LOG'"

  # 2. Segundo apply -> no vuelve a invocar el instalador
  : > "$CALL_LOG"
  if run_hook >/dev/null; then
    pass "caso 2: segundo apply termina bien"
  else
    fail "caso 2: segundo apply termina bien"
  fi
  check "caso 2: segundo apply no invoca el instalador" bash -c "[ ! -s '$CALL_LOG' ]"
  check "caso 2: el marcador sigue" [ -f "$MARKER" ]

  # 3. Instalador con salida distinta de 0 -> sin marcador y avisa
  reset_home
  if FAKE_INSTALLER_FAIL=1 run_hook >/dev/null 2>&1; then
    pass "caso 3: fallo del instalador (RF_APPLY_FULL=0) sale con 0"
  else
    fail "caso 3: fallo del instalador (RF_APPLY_FULL=0) sale con 0"
  fi
  check "caso 3: sin marcador tras el fallo" [ ! -f "$MARKER" ]
  if FAKE_INSTALLER_FAIL=1 RF_APPLY_FULL=1 run_hook >/dev/null 2>&1; then
    fail "caso 3: fallo del instalador con RF_APPLY_FULL=1 debe fallar"
  else
    pass "caso 3: fallo del instalador con RF_APPLY_FULL=1 falla"
  fi
  check "caso 3: sigue sin marcador" [ ! -f "$MARKER" ]

  # 4. Fallo de git pull -> sin marcador y avisa
  reset_home
  if FAKE_GIT_FAIL=1 run_hook >/dev/null 2>&1; then
    pass "caso 4: fallo de pull (RF_APPLY_FULL=0) sale con 0"
  else
    fail "caso 4: fallo de pull (RF_APPLY_FULL=0) sale con 0"
  fi
  check "caso 4: sin marcador tras el fallo de pull" [ ! -f "$MARKER" ]
  check "caso 4: no invocó el instalador" bash -c "! grep -Fq 'installer' '$CALL_LOG'"

  # 5. Clon ausente -> ravn-wt clone y luego el instalador
  reset_home
  rm -rf "$CLONE_DIR"
  if run_hook >/dev/null; then
    pass "caso 5: clona con ravn-wt cuando falta el clon local"
  else
    fail "caso 5: clona con ravn-wt cuando falta el clon local"
  fi
  check "caso 5: invocó ravn-wt clone con la URL" \
    grep -Fq "ravn-wt clone $REPO_URL" "$CALL_LOG"
  check "caso 5: sembró tras clonar" [ -f "$MARKER" ]

  # 6. Fallo del clon -> sin marcador
  reset_home
  rm -rf "$CLONE_DIR"
  if FAKE_WT_FAIL=1 run_hook >/dev/null 2>&1; then
    pass "caso 6: fallo de ravn-wt clone (RF_APPLY_FULL=0) sale con 0"
  else
    fail "caso 6: fallo de ravn-wt clone (RF_APPLY_FULL=0) sale con 0"
  fi
  check "caso 6: sin marcador tras el fallo del clon" [ ! -f "$MARKER" ]
  if FAKE_WT_FAIL=1 RF_APPLY_FULL=1 run_hook >/dev/null 2>&1; then
    fail "caso 6: fallo del clon con RF_APPLY_FULL=1 debe fallar"
  else
    pass "caso 6: fallo del clon con RF_APPLY_FULL=1 falla"
  fi
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

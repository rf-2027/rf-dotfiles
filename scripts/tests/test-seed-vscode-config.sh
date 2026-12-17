#!/usr/bin/env bash
# ==============================================================================
# test-seed-vscode-config.sh — Sembrado idempotente de la config de VS Code
# desde cursor-config vía run_after_seed-vscode-config.sh.tmpl.
#
# Verifica comportamiento observable en sandbox: nunca toca niri ni niri-classic
# de verdad. HOME, id, getent, sudo, git, pgrep, rm y el instalador son stubs o
# directorios temporales.
# - Guardas estáticas: ejecutable, sin /home/<usuario>, bash -n, shellcheck, sin
#   el literal niri-classic (los usuarios objetivo salen del grupo
#   personal-agents del manifiesto, leído en ejecución).
# - Usuarios que no aplican (guest, sandbox, otro) salen con 0 antes de getent,
#   git, /tmp y sudo, sin invocar ningún stub.
# - Siembra en un HOME sin config e invoca el instalador con la URL del repo.
# - El marcador se escribe solo con el instalador en 0.
# - Un segundo apply no vuelve a invocar el instalador.
# - Usa el clon local con `git pull --ff-only`; si falta, `ravn-wt clone`.
# - Fallo de pull o clon: sin marcador y avisa.
# - Guard: no siembra con settings/keybindings con contenido ni con marcador;
#   sí siembra archivos vacíos (0 bytes, espacios, `{}`, `[]`).
# - No siembra con VS Code corriendo, ni si arranca durante el sembrado.
# - Limpia /tmp/vscode_config_setup antes de cada corrida.
# - Sin marcador si crecieron las extensiones fallidas; el próximo apply reintenta.
# - Multi-usuario: siembra a niri directo y a niri-classic con sudo -u ... -H,
#   con homes resueltos por getent passwd; guest y sandbox no tocan nada.
# - Sin sudo avisa y sale 0; con RF_APPLY_FULL=1 falla.
# - AGENTS.md documenta el hook y su prueba.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK_TMPL="$REPO_ROOT/run_after_seed-vscode-config.sh.tmpl"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"
REPO_URL="https://github.com/robert-flo/cursor-config.git"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi bash; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done
ID_BIN="$(command -v id)"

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
  check "hook renderizado sin el literal niri-classic" \
    [ -z "$(grep -F 'niri-classic' "$WORK/hook.sh" || true)" ]
  check "hook pasa bash -n" bash -n "$WORK/hook.sh"
  if command -v shellcheck >/dev/null 2>&1; then
    check "hook pasa shellcheck" shellcheck "$WORK/hook.sh"
  fi

  for excluded_user in guest sandbox; do
    chezmoi execute-template --source="$REPO_ROOT" \
      --override-data "{\"chezmoi\":{\"username\":\"$excluded_user\",\"homeDir\":\"/tmp/fakehome\"}}" \
      < "$HOOK_TMPL" > "$WORK/hook-$excluded_user.sh"
    check "hook para $excluded_user pasa bash -n" bash -n "$WORK/hook-$excluded_user.sh"
  done
else
  fail "hook renderiza sin placeholders"
fi

# --- Ejecución real en sandbox -------------------------------------------------
if [ -x "$WORK/hook.sh" ]; then
  CLONE_DIR="$WORK/cursor-config/main"
  TEMPLATE_REPO="$WORK/template-repo"
  CALL_LOG="$WORK/calls.log"
  HOOK_MANIFEST="$REPO_ROOT/.chezmoidata/mcp-servers.json"
  export FAKE_HOMES="$WORK/homes"
  FAKE_UID_NIRI="$(id -u)"
  FAKE_UID_CLASSIC="$((FAKE_UID_NIRI + 1))"
  export FAKE_UID_NIRI FAKE_UID_CLASSIC
  HOME_DIR="$FAKE_HOMES/niri"
  HOME_CLASSIC="$FAKE_HOMES/niri-classic"

  mkdir -p "$WORK/bin" "$WORK/bin-sudo" "$CLONE_DIR/.git" "$TEMPLATE_REPO" \
    "$HOME_DIR" "$HOME_CLASSIC"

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
if [[ "${FAKE_EXT_FAIL:-0}" == "1" ]]; then
  mkdir -p "$HOME/.config/Code/User/backups"
  printf '%s\n' "== extension fallida simulada ==" \
    >> "$HOME/.config/Code/User/backups/extensiones_fallidas.log"
fi
if [[ "${FAKE_CODE_STARTS:-0}" == "1" ]]; then
  mkdir -p "${FAKE_CODE_RUNNING_DIR}"
  touch "${FAKE_CODE_RUNNING_DIR}/$(id -u)"
fi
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
  cat > "$WORK/bin/pgrep" <<'EOF'
#!/usr/bin/env bash
# Stub de `pgrep -u <uid> -x code`: corre solo si el test creó el flag del uid.
printf 'pgrep %s\n' "$*" >> "${FAKE_CALL_LOG}"
uid=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -u) uid="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[[ -n "$uid" && -e "${FAKE_CODE_RUNNING_DIR}/$uid" ]]
EOF
  cat > "$WORK/bin/getent" <<'EOF'
#!/usr/bin/env bash
# Stub de `getent passwd <usuario>`: homes y uids falsos, sin usuarios reales.
printf 'getent %s\n' "$*" >> "${FAKE_CALL_LOG}"
[[ "${1:-}" == "passwd" ]] || exit 2
case "${2:-}" in
  niri)
    printf 'niri:x:%s:1000::%s/niri:/bin/bash\n' "${FAKE_UID_NIRI}" "${FAKE_HOMES}" ;;
  niri-classic)
    printf 'niri-classic:x:%s:1001::%s/niri-classic:/bin/bash\n' "${FAKE_UID_CLASSIC}" "${FAKE_HOMES}" ;;
  *)
    exit 2 ;;
esac
EOF
  cat > "$WORK/bin/id" <<EOF
#!/usr/bin/env bash
# Stub de id: -un devuelve el usuario simulado del apply; el resto delega.
if [[ "\${1:-}" == "-un" ]]; then printf '%s\n' "\${FAKE_ID_USER:-niri}"; exit 0; fi
exec $ID_BIN "\$@"
EOF

  cat > "$WORK/bin-sudo/sudo" <<'EOF'
#!/usr/bin/env bash
# Stub de sudo: registra la invocación y corre el comando con el HOME del
# usuario pedido, como haría `sudo -u <usuario> -H`.
printf 'sudo %s\n' "$*" >> "${FAKE_CALL_LOG}"
if [[ "${FAKE_SUDO_FAIL:-0}" == "1" ]]; then
  echo "sudo: fallo simulado" >&2
  exit 1
fi
user=""
if [[ "${1:-}" == "-u" ]]; then
  user="$2"
  shift 2
fi
if [[ "${1:-}" == "-H" ]]; then
  shift
fi
if [[ -n "$user" ]]; then
  export HOME="${FAKE_HOMES}/$user"
fi
exec "$@"
EOF

  cat > "$WORK/bin/rm" <<'EOF'
#!/usr/bin/env bash
# Stub de rm: la primera vez que se pide borrar el directorio temporal
# (resto de otro usuario) falla y deja que el hook recurra a sudo.
if [[ "$*" == *"${FAKE_TEMP_SEED}"* && ! -e "${FAKE_RM_FLAG}" ]]; then
  printf 'rm-bloqueado %s\n' "$*" >> "${FAKE_CALL_LOG}"
  : > "${FAKE_RM_FLAG}"
  echo "rm: permiso denegado (simulado)" >&2
  exit 1
fi
exec /bin/rm "$@"
EOF
  chmod +x "$WORK/bin/git" "$WORK/bin/ravn-wt" "$WORK/bin/pgrep" \
    "$WORK/bin/getent" "$WORK/bin/rm" "$WORK/bin/id" "$WORK/bin-sudo/sudo"
  mkdir -p "$WORK/code-running"
  TEMP_SEED="$WORK/tmp/vscode_config_setup"

  # Vacío a propósito (VSCODE_SEED_TARGET_USERS="") resuelve los usuarios
  # desde el grupo personal-agents del manifiesto; sin la variable, niri.
  run_hook() {
    HOME="$HOME_DIR" \
      PATH="${HOOK_PATH:-$WORK/bin-sudo:$WORK/bin:$PATH}" \
      FAKE_CALL_LOG="$CALL_LOG" \
      FAKE_ID_USER="${FAKE_ID_USER:-niri}" \
      FAKE_CLONE_DIR="$CLONE_DIR" \
      FAKE_TEMPLATE_REPO="$TEMPLATE_REPO" \
      FAKE_INSTALLER_FAIL="${FAKE_INSTALLER_FAIL:-0}" \
      FAKE_GIT_FAIL="${FAKE_GIT_FAIL:-0}" \
      FAKE_WT_FAIL="${FAKE_WT_FAIL:-0}" \
      FAKE_SUDO_FAIL="${FAKE_SUDO_FAIL:-0}" \
      FAKE_TEMP_SEED="$TEMP_SEED" \
      FAKE_RM_FLAG="$WORK/rm-bloqueado" \
      VSCODE_SEED_TARGET_USERS="${VSCODE_SEED_TARGET_USERS-niri}" \
      VSCODE_SEED_MANIFEST="${VSCODE_SEED_MANIFEST:-$HOOK_MANIFEST}" \
      FAKE_CODE_RUNNING_DIR="$WORK/code-running" \
      FAKE_CODE_STARTS="${FAKE_CODE_STARTS:-0}" \
      FAKE_EXT_FAIL="${FAKE_EXT_FAIL:-0}" \
      VSCODE_SEED_TMP_DIR="$TEMP_SEED" \
      VSCODE_SEED_CLONE_DIR="$CLONE_DIR" \
      VSCODE_SEED_REPO_URL="$REPO_URL" \
      RF_APPLY_FULL="${RF_APPLY_FULL:-0}" \
      bash "$WORK/hook.sh"
  }

  reset_home() {
    rm -rf "$HOME_DIR" "$HOME_CLASSIC"
    mkdir -p "$HOME_DIR" "$HOME_CLASSIC"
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
  check "caso 2: segundo apply no invoca el instalador" \
    bash -c "! grep -Fq 'installer' '$CALL_LOG'"
  check "caso 2: el marcador sigue" [ -f "$MARKER" ]

  # 3. Instalador con salida distinta de 0 -> sin marcador y avisa
  reset_home
  if out="$(FAKE_INSTALLER_FAIL=1 run_hook 2>&1)"; then
    pass "caso 3: fallo del instalador (RF_APPLY_FULL=0) sale con 0"
  else
    fail "caso 3: fallo del instalador (RF_APPLY_FULL=0) sale con 0"
  fi
  check "caso 3: avisa del fallo del instalador" grep -Fq 'Aviso' <<< "$out"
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
  # 7. Guard de contenido: settings y keybindings con contenido -> no siembra
  reset_home
  mkdir -p "$HOME_DIR/.config/Code/User"
  printf '{"editor.fontSize": 15}\n' > "$HOME_DIR/.config/Code/User/settings.json"
  printf '[{"key":"ctrl+p"}]\n' > "$HOME_DIR/.config/Code/User/keybindings.json"
  if run_hook >/dev/null; then
    pass "caso 7: guard de contenido termina bien"
  else
    fail "caso 7: guard de contenido termina bien"
  fi
  check "caso 7: no invoca el instalador" bash -c "! grep -Fq 'installer' '$CALL_LOG'"
  check "caso 7: no escribe marcador" [ ! -f "$MARKER" ]

  # 8. Vacíos que cuentan como no sembrado: 0 bytes, espacios, {}, []
  n=0
  for empty in "" "   " "{}" "[]"; do
    n=$((n + 1))
    reset_home
    mkdir -p "$HOME_DIR/.config/Code/User"
    printf '%s' "$empty" > "$HOME_DIR/.config/Code/User/settings.json"
    printf '%s' "$empty" > "$HOME_DIR/.config/Code/User/keybindings.json"
    if run_hook >/dev/null && grep -Fq 'installer' "$CALL_LOG"; then
      pass "caso 8.$n: siembra con settings y keybindings '$empty'"
    else
      fail "caso 8.$n: siembra con settings y keybindings '$empty'"
    fi
  done

  # 8b. Falta uno de los dos -> siembra
  reset_home
  mkdir -p "$HOME_DIR/.config/Code/User"
  printf '{"editor.fontSize": 15}\n' > "$HOME_DIR/.config/Code/User/settings.json"
  if run_hook >/dev/null && grep -Fq 'installer' "$CALL_LOG"; then
    pass "caso 8b: siembra si falta keybindings.json"
  else
    fail "caso 8b: siembra si falta keybindings.json"
  fi

  # 9. VS Code corriendo -> no siembra, avisa y no escribe marcador
  reset_home
  touch "$WORK/code-running/$(id -u)"
  if out="$(run_hook 2>&1)"; then
    pass "caso 9: con VS Code corriendo termina bien"
  else
    fail "caso 9: con VS Code corriendo termina bien"
  fi
  check "caso 9: avisa que VS Code corre" grep -Fq 'VS Code está corriendo' <<< "$out"
  check "caso 9: no invoca el instalador" bash -c "! grep -Fq 'installer' '$CALL_LOG'"
  check "caso 9: no escribe marcador" [ ! -f "$MARKER" ]
  rm -f "$WORK/code-running/$(id -u)"

  # 10. VS Code arranca durante el sembrado -> re-chequeo veta el marcador
  reset_home
  if out="$(FAKE_CODE_STARTS=1 run_hook 2>&1)"; then
    pass "caso 10: carrera de VS Code termina sin error ruidoso"
  else
    fail "caso 10: carrera de VS Code termina sin error ruidoso"
  fi
  check "caso 10: avisa que VS Code arrancó" grep -Fq 'VS Code arrancó' <<< "$out"
  check "caso 10: el instalador sí corrió" grep -Fq 'installer' "$CALL_LOG"
  check "caso 10: sin marcador por la carrera" [ ! -f "$MARKER" ]
  rm -f "$WORK/code-running/$(id -u)"

  # 11. Resto del directorio temporal compartido -> se limpia antes de sembrar
  reset_home
  mkdir -p "$TEMP_SEED/resto-de-otro-usuario"
  if run_hook >/dev/null; then
    pass "caso 11: siembra con resto previo en el directorio temporal"
  else
    fail "caso 11: siembra con resto previo en el directorio temporal"
  fi
  check "caso 11: limpió $TEMP_SEED" [ ! -e "$TEMP_SEED" ]
  check "caso 11: escribió marcador" [ -f "$MARKER" ]

  # 11b. Resto que no se puede borrar sin sudo -> el hook lo borra con sudo
  reset_home
  mkdir -p "$TEMP_SEED/resto-de-otro-usuario"
  rm -f "$WORK/rm-bloqueado"
  if run_hook >/dev/null; then
    pass "caso 11b: siembra cuando el resto solo se puede borrar con sudo"
  else
    fail "caso 11b: siembra cuando el resto solo se puede borrar con sudo"
  fi
  check "caso 11b: el rm normal falló y se registró" \
    grep -Fq 'rm-bloqueado' "$CALL_LOG"
  check "caso 11b: pidió sudo para limpiar el resto de otro usuario" \
    grep -Fq "sudo rm -rf $TEMP_SEED" "$CALL_LOG"
  check "caso 11b: limpió $TEMP_SEED" [ ! -e "$TEMP_SEED" ]
  check "caso 11b: escribió marcador" [ -f "$MARKER" ]

  # 12. Extensiones fallidas nuevas -> sin marcador
  reset_home
  mkdir -p "$HOME_DIR/.config/Code/User/backups"
  printf '== fallo previo ==\n' > "$HOME_DIR/.config/Code/User/backups/extensiones_fallidas.log"
  if out="$(FAKE_EXT_FAIL=1 run_hook 2>&1)"; then
    pass "caso 12: extensiones fallidas termina sin error ruidoso"
  else
    fail "caso 12: extensiones fallidas termina sin error ruidoso"
  fi
  check "caso 12: avisa las extensiones fallidas" grep -Fq '1 extensiones fallidas' <<< "$out"
  check "caso 12: sin marcador con extensiones fallidas" [ ! -f "$MARKER" ]

  # 13. Reintento: un fallo parcial no deja marcador y el próximo apply siembra
  reset_home
  if FAKE_INSTALLER_FAIL=1 run_hook >/dev/null 2>&1; then :; fi
  check "caso 13: tras el fallo no hay marcador" [ ! -f "$MARKER" ]
  if run_hook >/dev/null; then
    pass "caso 13: el segundo apply reintenta y siembra"
  else
    fail "caso 13: el segundo apply reintenta y siembra"
  fi
  check "caso 13: marcador tras el reintento" [ -f "$MARKER" ]
  check "caso 13: el instalador corrió dos veces"     [ "$(grep -c 'installer' "$CALL_LOG")" = "2" ]

  # 14. Multi-usuario: los usuarios objetivo salen del grupo personal-agents del
  #     manifiesto (sin override): niri directo y niri-classic con sudo -u ... -H
  reset_home
  if VSCODE_SEED_TARGET_USERS="" run_hook >/dev/null; then
    pass "caso 14: siembra a niri y a niri-classic con los usuarios del manifiesto"
  else
    fail "caso 14: siembra a niri y a niri-classic con los usuarios del manifiesto"
  fi
  check "caso 14: sembró a niri sin sudo" \
    grep -Fq "installer HOME=$HOME_DIR args=$REPO_URL" "$CALL_LOG"
  check "caso 14: sembró a niri-classic con sudo -u niri-classic -H" \
    bash -c "grep -Fq 'sudo -u niri-classic -H' '$CALL_LOG' && grep -Fq 'installer HOME=$HOME_CLASSIC args=$REPO_URL' '$CALL_LOG'"
  check "caso 14: marcador de niri" \
    [ -f "$HOME_DIR/.local/state/rf-dotfiles/seed-vscode.done" ]
  check "caso 14: marcador de niri-classic" \
    [ -f "$HOME_CLASSIC/.local/state/rf-dotfiles/seed-vscode.done" ]

  # 14b. Manifiesto ausente o ilegible: avisa y sale 0; con RF_APPLY_FULL=1 falla
  reset_home
  if VSCODE_SEED_TARGET_USERS="" VSCODE_SEED_MANIFEST="$WORK/no-existe.json" \
    run_hook >/dev/null 2>&1; then
    pass "caso 14b: manifiesto ausente (RF_APPLY_FULL=0) sale con 0"
  else
    fail "caso 14b: manifiesto ausente (RF_APPLY_FULL=0) sale con 0"
  fi
  check "caso 14b: no invoca el instalador" bash -c "! grep -Fq 'installer' '$CALL_LOG'"
  if VSCODE_SEED_TARGET_USERS="" VSCODE_SEED_MANIFEST="$WORK/no-existe.json" \
    RF_APPLY_FULL=1 run_hook >/dev/null 2>&1; then
    fail "caso 14b: manifiesto ausente con RF_APPLY_FULL=1 debe fallar"
  else
    pass "caso 14b: manifiesto ausente con RF_APPLY_FULL=1 falla"
  fi

  # 15. Sin sudo: avisa por niri-classic y sale 0; con RF_APPLY_FULL=1 falla.
  #     PATH armado solo con stubs y enlaces a las herramientas del hook: sin los
  #     directorios del sistema, el /usr/bin/sudo real no está al alcance.
  NO_SUDO_BIN="$WORK/bin-nosudo"
  mkdir -p "$NO_SUDO_BIN"
  for bin in bash env cat date dirname mkdir mktemp tr wc; do
    ln -sfn "$(command -v "$bin")" "$NO_SUDO_BIN/$bin"
  done
  check "caso 15: el PATH de la prueba no tiene sudo" \
    bash -c "! PATH='$NO_SUDO_BIN:$WORK/bin' command -v sudo >/dev/null 2>&1"
  reset_home
  if out="$(HOOK_PATH="$NO_SUDO_BIN:$WORK/bin" VSCODE_SEED_TARGET_USERS="niri niri-classic" \
    run_hook 2>&1)"; then
    pass "caso 15: sin sudo avisa y sale con 0"
  else
    fail "caso 15: sin sudo avisa y sale con 0"
  fi
  check "caso 15: avisa que no puede sembrar niri-classic" \
    grep -Fq 'sin sudo no se puede sembrar niri-classic' <<< "$out"
  check "caso 15: sembró a niri igual" \
    [ -f "$HOME_DIR/.local/state/rf-dotfiles/seed-vscode.done" ]
  check "caso 15: no sembró a niri-classic" \
    [ ! -f "$HOME_CLASSIC/.local/state/rf-dotfiles/seed-vscode.done" ]
  check "caso 15: nunca invocó a sudo" \
    bash -c "! grep -Fq 'sudo ' '$CALL_LOG'"
  reset_home
  if HOOK_PATH="$NO_SUDO_BIN:$WORK/bin" VSCODE_SEED_TARGET_USERS="niri niri-classic" \
    RF_APPLY_FULL=1 run_hook >/dev/null 2>&1; then
    fail "caso 15: sin sudo con RF_APPLY_FULL=1 debe fallar"
  else
    pass "caso 15: sin sudo con RF_APPLY_FULL=1 falla"
  fi

  # 16. guest, sandbox y otro usuario salen con 0 sin tocar nada: ni getent, ni
  #     git, ni /tmp, ni sudo, ni el instalador. El control positivo después
  #     demuestra que el mismo entorno sí registra llamadas cuando corresponde.
  for other_user in guest sandbox rollo; do
    reset_home
    mkdir -p "$TEMP_SEED/resto-de-otro-usuario"
    if FAKE_ID_USER="$other_user" run_hook >/dev/null 2>&1; then
      pass "caso 16 ($other_user): sale con 0"
    else
      fail "caso 16 ($other_user): sale con 0"
    fi
    check "caso 16 ($other_user): no invoca ningún stub (log vacío y existente)" \
      bash -c "[ -e '$CALL_LOG' ] && [ ! -s '$CALL_LOG' ]"
    check "caso 16 ($other_user): no limpia /tmp" [ -d "$TEMP_SEED/resto-de-otro-usuario" ]
    check "caso 16 ($other_user): no crea config ni marcador" \
      bash -c "[ ! -e '$HOME_DIR/.config/Code' ] && [ ! -e '$HOME_DIR/.local/state/rf-dotfiles' ] && [ ! -e '$HOME_CLASSIC/.config/Code' ] && [ ! -e '$HOME_CLASSIC/.local/state/rf-dotfiles' ]"
  done
  rm -rf "$TEMP_SEED"
  reset_home
  FAKE_ID_USER=niri run_hook >/dev/null
  check "caso 16: control positivo, con id=niri el log registra el instalador" \
    grep -Fq "installer HOME=$HOME_DIR args=$REPO_URL" "$CALL_LOG"

  # 17. AGENTS.md documenta el hook y su prueba
  check "AGENTS.md documenta run_after_seed-vscode-config.sh.tmpl" \
    grep -Fq 'run_after_seed-vscode-config.sh.tmpl' "$AGENTS_DOC"
  check "AGENTS.md documenta scripts/tests/test-seed-vscode-config.sh" \
    grep -Fq 'scripts/tests/test-seed-vscode-config.sh' "$AGENTS_DOC"
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

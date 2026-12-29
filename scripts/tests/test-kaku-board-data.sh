#!/usr/bin/env bash
# ==============================================================================
# test-kaku-board-data.sh — Bootstrap declarativo de /z/kaku-board/OpenBoard.sqlite
# vía run_after_kaku-board-data.sh.tmpl.
#
# Verifica el comportamiento observable vía chezmoi y ejecución real en sandbox
# (sin tocar /z ni /z-home-repos):
# - Guardas estáticas: ejecutable, sin /home/<user>, bash -n, shellcheck.
# - Orden y paquetes: openboard + kaku-board + sqlite en packages.json, hook en
#   fase `after` posterior a install-packages (before) e install-repos-sync.
# - Matriz de perfiles (clavis, omarchy, nyxuri, clavis-upstream) y usuarios
#   (guest, sandbox).
# - Ejecución real en sandbox:
#   1. Repo existente -> ejecuta `make -C <repo> instalar` y crea el store.
#   2. Idempotencia -> si el store ya existe no invoca make ni ravn-wt y conserva
#      cambios locales.
#   3. Repo ausente -> clona con `ravn-wt clone` y luego ejecuta `make instalar`.
#   4. Paquetes faltantes (openboard/kaku-board) -> avisa y sale 0 (o falla con
#      RF_APPLY_FULL=1).
#   5. Fallo de `ravn-wt clone` -> avisa y sale 0 (o falla con RF_APPLY_FULL=1).
# - AGENTS.md documenta el hook y la prueba.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=lib/kaku-board-fixture.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/kaku-board-fixture.sh"
HOOK_TMPL="$REPO_ROOT/run_after_kaku-board-data.sh.tmpl"
PACKAGES_JSON="$REPO_ROOT/.chezmoidata/packages.json"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"
STATS_BIN="$REPO_ROOT/dot_local/bin/executable_rf-kaku-board-stats"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi bash jq make sqlite3; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
: > "$WORK/chezmoi.toml"

# --- Guardas estáticas y sintaxis ----------------------------------------------
check "run_after_kaku-board-data.sh.tmpl existe y es ejecutable" [ -x "$HOOK_TMPL" ]
check "hook sin rutas /home/<user>" \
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

# --- Orden y paquetes declarados -----------------------------------------------
check "packages.json declara kaku-board en personal" \
  jq -e '.packages.personal | index("kaku-board") != null' "$PACKAGES_JSON" >/dev/null
check "packages.json declara openboard en personal" \
  jq -e '.packages.personal | index("openboard") != null' "$PACKAGES_JSON" >/dev/null
check "packages.json declara ravn-git-bare-clone en personal" \
  jq -e '.packages.personal | index("ravn-git-bare-clone") != null' "$PACKAGES_JSON" >/dev/null
check "packages.json declara sqlite en official" \
  jq -e '.packages.official | index("sqlite") != null' "$PACKAGES_JSON" >/dev/null

# --- Matriz de perfiles y usuarios ---------------------------------------------
dump_scripts() {
  local profile="$1"
  local user="$2"
  local dest="$3"
  CHEZMOI_PROFILE="$profile" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/chezmoi.toml" \
    --persistent-state="$WORK/state.boltdb" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$WORK/fakehome\"}}" \
    --include=scripts -p relative > "$dest"
}

assert_has_line() { grep -Fxq "$2" "$1"; }
assert_no_line() { ! grep -Fxq "$2" "$1"; }

dump_scripts clavis niri "$WORK/scripts-clavis.txt"
dump_scripts omarchy rollo "$WORK/scripts-omarchy.txt"
dump_scripts nyxuri nyxuri "$WORK/scripts-nyxuri.txt"
dump_scripts clavis-upstream niri-upstream "$WORK/scripts-clavis-upstream.txt"
dump_scripts omarchy guest "$WORK/scripts-guest.txt"
dump_scripts omarchy sandbox "$WORK/scripts-sandbox.txt"

check "clavis incluye script kaku-board-data.sh" \
  assert_has_line "$WORK/scripts-clavis.txt" 'kaku-board-data.sh'
check "omarchy incluye script kaku-board-data.sh" \
  assert_has_line "$WORK/scripts-omarchy.txt" 'kaku-board-data.sh'
check "nyxuri incluye script kaku-board-data.sh" \
  assert_has_line "$WORK/scripts-nyxuri.txt" 'kaku-board-data.sh'
check "clavis-upstream excluye script kaku-board-data.sh" \
  assert_no_line "$WORK/scripts-clavis-upstream.txt" 'kaku-board-data.sh'
check "guest excluye script kaku-board-data.sh" \
  assert_no_line "$WORK/scripts-guest.txt" 'kaku-board-data.sh'
check "sandbox excluye script kaku-board-data.sh" \
  assert_no_line "$WORK/scripts-sandbox.txt" 'kaku-board-data.sh'

# Verificar que kaku-board-data.sh corre después de install-repos-sync.sh en after
line_repos="$(grep -Fn 'install-repos-sync.sh' "$WORK/scripts-clavis.txt" | cut -d: -f1)"
line_kaku="$(grep -Fn 'kaku-board-data.sh' "$WORK/scripts-clavis.txt" | cut -d: -f1)"
line_sync="$(grep -Fn 'kaku-board-sync-install.sh' "$WORK/scripts-clavis.txt" | cut -d: -f1)"
is_after_repos_sync() { [[ -n "$line_repos" && -n "$line_kaku" && "$line_kaku" -gt "$line_repos" ]]; }
is_before_timer_install() { [[ -n "$line_kaku" && -n "$line_sync" && "$line_kaku" -lt "$line_sync" ]]; }
check "kaku-board-data.sh corre después de install-repos-sync.sh" is_after_repos_sync
check "kaku-board-data.sh corre antes de kaku-board-sync-install.sh" is_before_timer_install
check "slug rf-2027 en el hook de datos" grep -Fq 'rf-2027/kaku-board-data' "$HOOK_TMPL"

# --- Ejecución real en sandbox -------------------------------------------------
if [ -x "$WORK/hook.sh" ]; then
  mkdir -p "$WORK/bin" "$WORK/template-repo" "$WORK/worktrees/kaku-board-data/main" "$WORK/bare" "$WORK/store"

  # Dump SQLite con esquema real (tablas en singular) y PRAGMA user_version
  kaku_init_store "$WORK/seed.sqlite" 3
  kaku_seed_demo "$WORK/seed.sqlite"
  kaku_dump_sql "$WORK/seed.sqlite" "$WORK/template-repo/board.sql"

  # Makefile mínimo compatible con el contrato de kaku-board-data (`instalar`)
  cat > "$WORK/template-repo/Makefile" <<'EOF'
SHELL := /usr/bin/env bash
STORE ?= /tmp/OpenBoard.sqlite
DUMP ?= board.sql
SQLITE3 ?= sqlite3
SKIP_PERMS ?= 0

.PHONY: instalar
instalar:
	@set -euo pipefail; \
	printf 'make-instalar STORE=%s SKIP_PERMS=%s\n' "$(STORE)" "$(SKIP_PERMS)" >> "$${FAKE_CALL_LOG}"; \
	mkdir -p "$$(dirname "$(STORE)")"; \
	rm -f "$(STORE)" "$(STORE)-wal" "$(STORE)-shm"; \
	$(SQLITE3) -bail "$(STORE)" < "$(DUMP)"; \
	$(SQLITE3) "$(STORE)" "PRAGMA journal_mode=WAL;" >/dev/null; \
	OPENBOARD_STORE="$(STORE)" kaku-board projects >/dev/null
EOF

  cp "$WORK/template-repo/Makefile" "$WORK/template-repo/board.sql" \
    "$WORK/worktrees/kaku-board-data/main/"

  # Binarios simulados: kaku-board, openboard y ravn-wt
  cat > "$WORK/bin/kaku-board" <<'EOF'
#!/usr/bin/env bash
printf 'kaku-board %s STORE=%s\n' "$*" "${OPENBOARD_STORE:-}" >> "${FAKE_CALL_LOG}"
test -s "${OPENBOARD_STORE:-}"
EOF

  cat > "$WORK/bin/openboard" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

  cat > "$WORK/bin/ravn-wt" <<'EOF'
#!/usr/bin/env bash
printf 'ravn-wt %s\n' "$*" >> "${FAKE_CALL_LOG}"
if [[ "${FAKE_WT_FAIL:-0}" == "1" ]]; then
  exit 1
fi
mkdir -p "${KAKU_BOARD_WORKTREES_HOME}/kaku-board-data/main"
cp "${FAKE_TEMPLATE_REPO}/Makefile" "${FAKE_TEMPLATE_REPO}/board.sql" \
  "${KAKU_BOARD_WORKTREES_HOME}/kaku-board-data/main/"
EOF
  chmod +x "$WORK/bin/kaku-board" "$WORK/bin/openboard" "$WORK/bin/ravn-wt"

  TARGET_STORE="$WORK/store/OpenBoard.sqlite"
  mkdir -p "$WORK/snapshots" "$WORK/notify-bin"
  cat > "$WORK/notify-bin/notify-send" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_NOTIFY_LOG:?}"
EOF
  chmod +x "$WORK/notify-bin/notify-send"
  : > "$WORK/notify.log"

  run_hook() {
    PATH="$WORK/notify-bin:$WORK/bin:$PATH" \
      FAKE_CALL_LOG="$WORK/calls.log" \
      FAKE_TEMPLATE_REPO="$WORK/template-repo" \
      FAKE_WT_FAIL="${FAKE_WT_FAIL:-0}" \
      FAKE_NOTIFY_LOG="$WORK/notify.log" \
      KAKU_BOARD_STORE="$TARGET_STORE" \
      KAKU_BOARD_WORKTREES_HOME="$WORK/worktrees" \
      KAKU_BOARD_BARE_HOME="$WORK/bare" \
      KAKU_BOARD_DATA_FALLBACK_DIR="${KAKU_BOARD_DATA_FALLBACK_DIR:-$WORK/nonexistent-fallback}" \
      KAKU_BOARD_SNAPSHOT_DIR="$WORK/snapshots" \
      KAKU_BOARD_NOTIFY="$WORK/notify-bin/notify-send" \
      KAKU_BOARD_SKIP_PERMS=1 \
      RF_KAKU_BOARD_STATS="$STATS_BIN" \
      RF_APPLY_FULL="${RF_APPLY_FULL:-0}" \
      bash "$WORK/hook.sh"
  }

  # 1. Repo ya presente -> ejecuta make instalar y crea DB válida
  : > "$WORK/calls.log"
  if run_hook >/dev/null; then
    pass "caso 1: hook instala DB cuando repo ya existe"
  else
    fail "caso 1: hook instala DB cuando repo ya existe"
  fi
  check "caso 1: OpenBoard.sqlite fue creado y no está vacío" [ -s "$TARGET_STORE" ]
  check "caso 1: integrity_check es ok" \
    [ "$(sqlite3 "$TARGET_STORE" 'PRAGMA integrity_check;')" = "ok" ]
  check "caso 1: journal_mode es wal" \
    [ "$(sqlite3 "$TARGET_STORE" 'PRAGMA journal_mode;')" = "wal" ]
  check "caso 1: user_version se preserva (=3)" \
    [ "$(sqlite3 "$TARGET_STORE" 'PRAGMA user_version;')" = "3" ]
  check "caso 1: invocó make instalar sin clonar con ravn-wt" \
    bash -c "grep -Fq 'make-instalar' '$WORK/calls.log' && ! grep -Fq 'ravn-wt' '$WORK/calls.log'"
  check "caso 1: verificó kaku-board projects" \
    grep -Fq "kaku-board projects STORE=$TARGET_STORE" "$WORK/calls.log"

  # 2. Idempotencia: store CON datos (filas) no se pisa
  sqlite3 "$TARGET_STORE" "INSERT INTO project(id, name) VALUES ('p2', 'LocalChange');"
  : > "$WORK/calls.log"
  second_out="$(run_hook)"
  check "caso 2: segundo apply reporta ya instalada con conteo de filas" \
    grep -Eq 'ya instalada \(2 proyectos, 1 tareas\)' <<< "$second_out"
  check "caso 2: segundo apply no invoca make ni ravn-wt" \
    [ ! -s "$WORK/calls.log" ]
  check "caso 2: cambios locales en SQLite se conservan intactos" \
    [ "$(sqlite3 "$TARGET_STORE" "SELECT count(*) FROM project WHERE name='LocalChange';")" = "1" ]

  # 2b. Solo esquema: no dice «ya instalada»; snapshot y reemplaza
  sqlite3 "$TARGET_STORE" "DELETE FROM project; DELETE FROM task;"
  : > "$WORK/calls.log"
  schema_out="$(run_hook)"
  schema_not_installed() { ! grep -Fq 'ya instalada' <<< "$schema_out"; }
  check "caso esquema: no reporta ya instalada" schema_not_installed
  check "caso esquema: invocó make instalar para reemplazar" \
    grep -Fq 'make-instalar' "$WORK/calls.log"
  check "caso esquema: restauró el proyecto Demo del volcado" \
    [ "$(sqlite3 "$TARGET_STORE" "SELECT count(*) FROM project WHERE name='Demo';")" = "1" ]
  check "caso esquema: dejó snapshot local" \
    [ -n "$(find "$WORK/snapshots" -name 'OpenBoard-*.sqlite' -print -quit)" ]

  # 2c. Solo esquema y base abierta: no reemplaza, exit 1
  sqlite3 "$TARGET_STORE" "DELETE FROM project; DELETE FROM task;"
  python3 -c 'import sys,time; f=open(sys.argv[1],"r+b"); f.read(1); time.sleep(30)' "$TARGET_STORE" &
  hold_pid=$!
  for _ in $(seq 1 50); do
    if [[ -n "$(find /proc/$hold_pid/fd -lname "$TARGET_STORE" 2>/dev/null)" ]]; then
      break
    fi
    sleep 0.05
  done
  : > "$WORK/calls.log"
  : > "$WORK/notify.log"
  open_rc=0
  open_out="$(RF_APPLY_FULL=1 run_hook 2>&1)" || open_rc=$?
  kill "$hold_pid" 2>/dev/null || true
  wait "$hold_pid" 2>/dev/null || true
  check "caso abierta: sale con 1" [ "$open_rc" -eq 1 ]
  check "caso abierta: no invoca make instalar" [ ! -s "$WORK/calls.log" ]
  check "caso abierta: pide cerrar OpenBoard/KakuBoard" \
    grep -Fiq 'cerrá OpenBoard/KakuBoard' <<< "$open_out"
  check "caso abierta: emite notify-send" [ -s "$WORK/notify.log" ]
  check "caso abierta: conserva 0 proyectos" \
    [ "$(sqlite3 "$TARGET_STORE" "SELECT count(*) FROM project;")" = "0" ]

  # 2d. Corrupta: snapshot, exit 1, no reemplaza
  printf 'esto no es sqlite\n' > "$TARGET_STORE"
  : > "$WORK/calls.log"
  corrupt_rc=0
  corrupt_out="$(run_hook 2>&1)" || corrupt_rc=$?
  check "caso corrupta: sale con 1" [ "$corrupt_rc" -eq 1 ]
  check "caso corrupta: no invoca make" [ ! -s "$WORK/calls.log" ]
  check "caso corrupta: menciona corrupta" grep -Fiq 'corrupta' <<< "$corrupt_out"

  # 2e. Fuente por contenido: el worktree tiene board.sql vacío y el fallback tiene tareas
  rm -f "$TARGET_STORE"
  mkdir -p "$WORK/fallback-data" "$WORK/worktrees/kaku-board-data/main"
  kaku_init_store "$WORK/empty.sqlite" 3
  kaku_dump_sql "$WORK/empty.sqlite" "$WORK/worktrees/kaku-board-data/main/board.sql"
  cp "$WORK/template-repo/Makefile" "$WORK/worktrees/kaku-board-data/main/"
  cp "$WORK/template-repo/Makefile" "$WORK/template-repo/board.sql" "$WORK/fallback-data/"
  : > "$WORK/calls.log"
  if KAKU_BOARD_DATA_FALLBACK_DIR="$WORK/fallback-data" run_hook >/dev/null; then
    pass "caso fuente: elige el dump con tareas del fallback"
  else
    fail "caso fuente: elige el dump con tareas del fallback"
  fi
  check "caso fuente: instaló el proyecto Demo (del fallback)" \
    [ "$(sqlite3 "$TARGET_STORE" "SELECT count(*) FROM project WHERE name='Demo';")" = "1" ]

  # 3. Repo ausente -> clona con ravn-wt clone rf-2027/kaku-board-data y luego instala
  rm -rf "$WORK/store" "$WORK/worktrees/kaku-board-data"
  mkdir -p "$WORK/store"
  : > "$WORK/calls.log"
  if run_hook >/dev/null; then
    pass "caso 3: clona con ravn-wt e instala DB cuando el repo no existe"
  else
    fail "caso 3: clona con ravn-wt e instala DB cuando el repo no existe"
  fi
  check "caso 3: invocó ravn-wt clone rf-2027/kaku-board-data" \
    grep -Fq 'ravn-wt clone' "$WORK/calls.log"
  check "caso 3: pasó rf-2027/kaku-board-data a ravn-wt" \
    grep -Fq 'rf-2027/kaku-board-data' "$WORK/calls.log"
  check "caso 3: creó OpenBoard.sqlite tras clonar" [ -s "$TARGET_STORE" ]

  # 4. Paquetes faltantes (sin openboard / kaku-board)
  rm -rf "$WORK/store"
  if KAKU_BOARD_BIN="missing-kaku-board-bin" RF_APPLY_FULL=0 run_hook >/dev/null 2>&1; then
    pass "caso 4: sin kaku-board (RF_APPLY_FULL=0) avisa y sale con 0"
  else
    fail "caso 4: sin kaku-board (RF_APPLY_FULL=0) avisa y sale con 0"
  fi
  if KAKU_BOARD_BIN="missing-kaku-board-bin" RF_APPLY_FULL=1 run_hook >/dev/null 2>&1; then
    fail "caso 4: sin kaku-board (RF_APPLY_FULL=1) debe fallar"
  else
    pass "caso 4: sin kaku-board (RF_APPLY_FULL=1) falla"
  fi
  if KAKU_BOARD_OPENBOARD_BIN="missing-openboard-bin" RF_APPLY_FULL=1 run_hook >/dev/null 2>&1; then
    fail "caso 4: sin openboard (RF_APPLY_FULL=1) debe fallar"
  else
    pass "caso 4: sin openboard (RF_APPLY_FULL=1) falla"
  fi

  # 5. Fallo de ravn-wt clone (p. ej. sin red/SSH)
  rm -rf "$WORK/store" "$WORK/worktrees/kaku-board-data"
  if FAKE_WT_FAIL=1 RF_APPLY_FULL=0 run_hook >/dev/null 2>&1; then
    pass "caso 5: fallo de ravn-wt clone (RF_APPLY_FULL=0) avisa y sale con 0"
  else
    fail "caso 5: fallo de ravn-wt clone (RF_APPLY_FULL=0) avisa y sale con 0"
  fi
  if FAKE_WT_FAIL=1 RF_APPLY_FULL=1 run_hook >/dev/null 2>&1; then
    fail "caso 5: fallo de ravn-wt clone (RF_APPLY_FULL=1) debe fallar"
  else
    pass "caso 5: fallo de ravn-wt clone (RF_APPLY_FULL=1) falla"
  fi
fi

# --- Wrapper MCP ---------------------------------------------------------------
MCP_BIN="$REPO_ROOT/dot_local/bin/executable_rf-kaku-board-mcp"
check "rf-kaku-board-stats existe y es ejecutable" [ -x "$STATS_BIN" ]
check "rf-kaku-board-stats cuenta tablas en singular" grep -Fq 'table_count "$db" project' "$STATS_BIN"
check "wrapper rf-kaku-board-mcp existe y es ejecutable" [ -x "$MCP_BIN" ]
check "wrapper rf-kaku-board-mcp sin /home/<user>" \
  [ -z "$(grep -F '/home/' "$MCP_BIN" || true)" ]
check "wrapper rf-kaku-board-mcp pasa bash -n" bash -n "$MCP_BIN"

mcp_store="$WORK/mcp-store/OpenBoard.sqlite"
mkdir -p "$WORK/mcp-store" "$WORK/mcp-bin"
cat > "$WORK/mcp-bin/kaku-board" <<'EOF'
#!/usr/bin/env bash
printf 'kaku-board-mcp %s\n' "$*" >> "${FAKE_MCP_LOG:?}"
echo started
EOF
chmod +x "$WORK/mcp-bin/kaku-board"
: > "$WORK/mcp.log"

mcp_run() {
  PATH="$WORK/mcp-bin:$PATH" \
    FAKE_MCP_LOG="$WORK/mcp.log" \
    OPENBOARD_STORE="$mcp_store" \
    KAKU_BOARD_BIN="$WORK/mcp-bin/kaku-board" \
    RF_KAKU_BOARD_STATS="$STATS_BIN" \
    "$MCP_BIN" "$@"
}

rm -f "$mcp_store"
: > "$WORK/mcp.log"
mcp_rc=0
mcp_err="$(mcp_run mcp 2>&1 >/dev/null)" || mcp_rc=$?
check "wrapper MCP store ausente: exit != 0" [ "$mcp_rc" -ne 0 ]
check "wrapper MCP store ausente: no crea el archivo" [ ! -e "$mcp_store" ]
check "wrapper MCP store ausente: no lanza kaku-board" [ ! -s "$WORK/mcp.log" ]
check "wrapper MCP store ausente: stderr claro" grep -Fq 'no existe' <<< "$mcp_err"

kaku_init_store "$mcp_store" 3
: > "$WORK/mcp.log"
mcp_rc=0
mcp_err="$(mcp_run mcp 2>&1 >/dev/null)" || mcp_rc=$?
check "wrapper MCP solo esquema: exit != 0" [ "$mcp_rc" -ne 0 ]
check "wrapper MCP solo esquema: no lanza kaku-board" [ ! -s "$WORK/mcp.log" ]
check "wrapper MCP solo esquema: stderr menciona esquema" grep -Fiq 'esquema' <<< "$mcp_err"

kaku_seed_demo "$mcp_store"
: > "$WORK/mcp.log"
mcp_rc=0
mcp_run mcp >/dev/null || mcp_rc=$?
check "wrapper MCP con datos: exit 0" [ "$mcp_rc" -eq 0 ]
check "wrapper MCP con datos: exec kaku-board mcp" grep -Fq 'kaku-board-mcp mcp' "$WORK/mcp.log"

# --- Documentación en AGENTS.md ------------------------------------------------
check "AGENTS.md documenta run_after_kaku-board-data.sh.tmpl" \
  grep -Fq 'run_after_kaku-board-data.sh.tmpl' "$AGENTS_DOC"
check "AGENTS.md documenta scripts/tests/test-kaku-board-data.sh" \
  grep -Fq 'scripts/tests/test-kaku-board-data.sh' "$AGENTS_DOC"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

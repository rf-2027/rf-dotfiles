#!/usr/bin/env bash
# ==============================================================================
# test-kaku-board-sync.sh — Pruebas de aceptación para rf-kaku-board-sync
# (comando de respaldo horario del tablero KakuBoard con guardas).
#
# Autocontenido en directorios temporales: nunca toca /z/kaku-board,
# /z/kaku-board-sync ni el $HOME real.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SYNC_BIN="$REPO_ROOT/dot_local/bin/executable_rf-kaku-board-sync"
HOOK_TMPL="$REPO_ROOT/run_onchange_after_kaku-board-sync-install.sh.tmpl"
MCP_BIN="$REPO_ROOT/dot_local/bin/executable_rf-kaku-board-mcp"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in bash git make sqlite3 flock chezmoi; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# --- 1. Guardas estáticas y --help --------------------------------------------
check_no_home_paths() { [[ -f "$SYNC_BIN" ]] && ! grep -Fq '/home/' "$SYNC_BIN"; }
check_help_long() { "$SYNC_BIN" --help | grep -i 'rf-kaku-board-sync' >/dev/null; }
check_help_short() { "$SYNC_BIN" -h >/dev/null; }
check_no_forbidden_make() {
  [[ -f "$SYNC_BIN" ]] &&
    ! grep -Ev '^[[:space:]]*#' "$SYNC_BIN" | grep -Eq '(MAKE_BIN|make)[[:space:]].*\b(diff|bajar|sync)\b'
}

check "executable_rf-kaku-board-sync existe y es ejecutable" [ -x "$SYNC_BIN" ]
check "slug canónico rf-2027 en rf-kaku-board-sync" grep -Fq 'rf-2027/kaku-board-data' "$SYNC_BIN"
check "sin rutas /home/<user> codificadas" check_no_home_paths
check "pasa bash -n" bash -n "$SYNC_BIN"
if command -v shellcheck >/dev/null 2>&1; then
  check "pasa shellcheck" shellcheck "$SYNC_BIN"
fi
check "--help sale con 0 y muestra uso" check_help_long
check "-h sale con 0" check_help_short
check "nunca invoca make diff, make bajar ni make sync" check_no_forbidden_make

# --- Entorno aislado para pruebas de comportamiento ---------------------------
TEST_HOME="$WORK/home"
TEST_GITCONFIG="$WORK/gitconfig"
FAKE_BIN="$WORK/fakebin"
mkdir -p "$TEST_HOME" "$FAKE_BIN"

cat > "$TEST_GITCONFIG" <<'EOF'
[user]
	name = Roberto Flores
	email = test@example.com
[commit]
	gpgsign = false
[init]
	defaultBranch = main
EOF

# Notificador falso: registra cada invocación exitosa como una línea en FAKE_NOTIFY_LOG
cat > "$FAKE_BIN/notify-send" <<'EOF'
#!/usr/bin/env bash
if [[ "${FAKE_NOTIFY_RC:-0}" -ne 0 ]]; then
  exit "${FAKE_NOTIFY_RC}"
fi
printf '%s\n' "$*" >> "${FAKE_NOTIFY_LOG:?}"
EOF
chmod +x "$FAKE_BIN/notify-send"

# Makefile compatible con el contrato real `subir` de kaku-board-data
write_contract_makefile() {
  local dest="$1"
  cat > "$dest/Makefile" <<'EOF'
SHELL := /usr/bin/env bash
STORE   ?= /z/kaku-board/OpenBoard.sqlite
DUMP    ?= board.sql
SQLITE3 ?= sqlite3

DUMP_STORE = ( $(SQLITE3) -cmd ".timeout 5000" "$(STORE)" ".dump" && \
	printf 'PRAGMA user_version=%s;\n' "$$($(SQLITE3) -cmd ".timeout 5000" "$(STORE)" "PRAGMA user_version;")" )

.PHONY: subir diff bajar sync
subir:
	@set -euo pipefail; \
	if [ ! -f "$(STORE)" ]; then printf "ERROR: No existe STORE\n" >&2; exit 1; fi; \
	integrity="$$($(SQLITE3) -cmd ".timeout 5000" "$(STORE)" "PRAGMA integrity_check;")"; \
	if [ "$$integrity" != "ok" ]; then printf "ERROR: integrity_check=%s\n" "$$integrity" >&2; exit 1; fi; \
	uv="$$($(SQLITE3) -cmd ".timeout 5000" "$(STORE)" "PRAGMA user_version;")"; \
	if [ "$$uv" = "0" ]; then printf "ERROR: user_version=0\n" >&2; exit 1; fi; \
	tmp="$$(mktemp "$(CURDIR)/.board.sql.XXXXXX.tmp")"; \
	trap 'rm -f "$$tmp"' EXIT; \
	$(DUMP_STORE) > "$$tmp"; \
	if [ ! -s "$$tmp" ] || ! grep -q '^COMMIT;' "$$tmp"; then exit 1; fi; \
	mv -f "$$tmp" "$(DUMP)"; \
	if [ -z "$$(git status --porcelain -- "$(DUMP)")" ]; then exit 0; fi; \
	git add -- "$(DUMP)"; \
	git commit --quiet -m "sync: actualizar $(DUMP)"; \
	git push --quiet; \
	printf "OK: %s actualizado y sincronizado.\n" "$(DUMP)"

diff bajar sync:
	@printf "ERROR: target prohibido $@ invocado\n" >&2; exit 99
EOF
}

git_iso() {
  GIT_CONFIG_GLOBAL="$TEST_GITCONFIG" GIT_CONFIG_NOSYSTEM=1 HOME="$TEST_HOME" git "$@"
}

setup_case() {
  local dir="$WORK/case-$1"
  mkdir -p "$dir/store" "$dir/state" "$dir/runtime"
  : > "$dir/notify.log"

  git_iso init --quiet --bare -b main "$dir/remote.git"
  git_iso clone --quiet "$dir/remote.git" "$dir/clone" 2>/dev/null
  git_iso -C "$dir/clone" checkout --quiet -b main 2>/dev/null || true

  sqlite3 "$dir/store/OpenBoard.sqlite" \
    "PRAGMA journal_mode=WAL;
     CREATE TABLE projects(id INTEGER PRIMARY KEY, name TEXT);
     CREATE TABLE tasks(id INTEGER PRIMARY KEY, title TEXT NOT NULL);
     CREATE TABLE lanes(id INTEGER PRIMARY KEY);
     CREATE TABLE labels(id INTEGER PRIMARY KEY);
     INSERT INTO projects(name) VALUES ('P1');
     INSERT INTO tasks(title) VALUES ('Inicial');
     PRAGMA user_version=7;" >/dev/null

  write_contract_makefile "$dir/clone"
  {
    sqlite3 -cmd ".timeout 5000" "$dir/store/OpenBoard.sqlite" ".dump"
    printf 'PRAGMA user_version=%s;\n' "$(sqlite3 -cmd ".timeout 5000" "$dir/store/OpenBoard.sqlite" "PRAGMA user_version;")"
  } > "$dir/clone/board.sql"

  git_iso -C "$dir/clone" add Makefile board.sql
  git_iso -C "$dir/clone" commit --quiet -m "init board"
  git_iso -C "$dir/clone" push --quiet -u origin main

  git_iso clone --quiet "$dir/remote.git" "$dir/peer"
  printf '%s\n' "$dir"
}

run_sync() {
  local dir="$1"
  shift
  env \
    HOME="$TEST_HOME" \
    GIT_CONFIG_GLOBAL="$TEST_GITCONFIG" \
    GIT_CONFIG_NOSYSTEM=1 \
    XDG_RUNTIME_DIR="$dir/runtime" \
    FAKE_NOTIFY_LOG="$dir/notify.log" \
    RF_KAKU_BOARD_STORE="$dir/store/OpenBoard.sqlite" \
    RF_KAKU_BOARD_SYNC_DIR="$dir/clone" \
    RF_KAKU_BOARD_REPO_URL="$dir/remote.git" \
    RF_KAKU_BOARD_STATE_DIR="$dir/state" \
    RF_KAKU_BOARD_LOCK="$dir/runtime/rf-kaku-board-sync.lock" \
    RF_KAKU_BOARD_SNAPSHOT_DIR="$dir/snapshots" \
    RF_KAKU_BOARD_NOTIFY="$FAKE_BIN/notify-send" \
    "$@" \
    "$SYNC_BIN"
}

remote_head() { git_iso --git-dir="$1/remote.git" rev-parse refs/heads/main; }
remote_count() { git_iso --git-dir="$1/remote.git" rev-list --count refs/heads/main; }
notify_count() { wc -l < "$1/notify.log" | tr -d ' '; }
file_sha() { sha256sum "$1" | awk '{print $1}'; }
remote_board_has() { git_iso --git-dir="$1/remote.git" show refs/heads/main:board.sql | grep -Fq "$2"; }

# --- 2. Sin cambios -----------------------------------------------------------
C_NOOP="$(setup_case noop)"
head_before="$(remote_head "$C_NOOP")"
rc=0
run_sync "$C_NOOP" >/dev/null 2>&1 || rc=$?
check "sin cambios: sale con 0" [ "$rc" -eq 0 ]
check "sin cambios: no crea commit ni push en remoto" [ "$(remote_head "$C_NOOP")" = "$head_before" ]
check "sin cambios: no emite notificación" [ "$(notify_count "$C_NOOP")" -eq 0 ]

# --- 3. Con cambios -----------------------------------------------------------
C_CHANGE="$(setup_case change)"
head_before="$(remote_head "$C_CHANGE")"
sqlite3 "$C_CHANGE/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Nueva tarea');"
rc=0
run_sync "$C_CHANGE" >/dev/null 2>&1 || rc=$?
check "con cambios: sale con 0" [ "$rc" -eq 0 ]
check "con cambios: crea un commit nuevo en remoto" [ "$(remote_head "$C_CHANGE")" != "$head_before" ]
check "con cambios: remoto contiene el nuevo registro en board.sql" remote_board_has "$C_CHANGE" "Nueva tarea"
check "con cambios: no emite notificación" [ "$(notify_count "$C_CHANGE")" -eq 0 ]

# --- 3b. Store faltante -------------------------------------------------------
C_NOSTORE="$(setup_case nostore)"
rm -f "$C_NOSTORE/store/OpenBoard.sqlite"
rc=0
run_sync "$C_NOSTORE" >/dev/null 2>&1 || rc=$?
check "store faltante: sale distinto de 0" [ "$rc" -ne 0 ]
check "store faltante: emite notificación" [ "$(notify_count "$C_NOSTORE")" -eq 1 ]

# --- 3c. Commit local pendiente de push (tras fallo transitorio previo) -------
C_STRANDED="$(setup_case stranded)"
sqlite3 "$C_STRANDED/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Pendiente de push');"
{
  sqlite3 -cmd ".timeout 5000" "$C_STRANDED/store/OpenBoard.sqlite" ".dump"
  printf 'PRAGMA user_version=%s;\n' "$(sqlite3 -cmd ".timeout 5000" "$C_STRANDED/store/OpenBoard.sqlite" "PRAGMA user_version;")"
} > "$C_STRANDED/clone/board.sql"
git_iso -C "$C_STRANDED/clone" add board.sql
git_iso -C "$C_STRANDED/clone" commit --quiet -m "sync: commit local sin push"
printf '%s' 'subir-failed' > "$C_STRANDED/state/last-alert"
stranded_local_head="$(git_iso -C "$C_STRANDED/clone" rev-parse HEAD)"
rc=0
run_sync "$C_STRANDED" >/dev/null 2>&1 || rc=$?
check "commit local pendiente: sale con 0 y empuja sin perder el respaldo" [ "$rc" -eq 0 ]
check "commit local pendiente: remoto alcanza el HEAD local" [ "$(remote_head "$C_STRANDED")" = "$stranded_local_head" ]
check "commit local pendiente: remoto contiene el cambio pendiente" remote_board_has "$C_STRANDED" "Pendiente de push"
check "commit local pendiente: limpia la alerta previa tras empujar" [ ! -e "$C_STRANDED/state/last-alert" ]

# --- 4. Origin adelante -------------------------------------------------------
# 4a. origin solo adelante (clon sin commits propios): auto-repara con fast-forward y sube.
C_AHEAD="$(setup_case ahead)"
printf '%s\n' '-- cambio remoto' >> "$C_AHEAD/peer/board.sql"
git_iso -C "$C_AHEAD/peer" add board.sql
git_iso -C "$C_AHEAD/peer" commit --quiet -m "remote update"
git_iso -C "$C_AHEAD/peer" push --quiet
sqlite3 "$C_AHEAD/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Cambio local');"
rc=0
run_sync "$C_AHEAD" >/dev/null 2>&1 || rc=$?
check "origin adelante sin commits propios: sale con 0 (auto-repara)" [ "$rc" -eq 0 ]
check "origin adelante sin commits propios: remoto contiene el cambio local" remote_board_has "$C_AHEAD" "Cambio local"
check "origin adelante sin commits propios: el commit ajeno queda como ancestro" \
  git_iso --git-dir="$C_AHEAD/remote.git" merge-base --is-ancestor "$(git_iso -C "$C_AHEAD/peer" rev-parse HEAD)" refs/heads/main
check "origin adelante sin commits propios: no emite notificación" [ "$(notify_count "$C_AHEAD")" -eq 0 ]

# 4b. Divergencia real (clon con commit propio + origin adelante): frena.
C_DIVERGE="$(setup_case diverge)"
printf '%s\n' '-- cambio remoto' >> "$C_DIVERGE/peer/board.sql"
git_iso -C "$C_DIVERGE/peer" add board.sql
git_iso -C "$C_DIVERGE/peer" commit --quiet -m "remote update"
git_iso -C "$C_DIVERGE/peer" push --quiet
printf '%s\n' '-- commit local propio' >> "$C_DIVERGE/clone/board.sql"
git_iso -C "$C_DIVERGE/clone" commit -aqm "local update"
sqlite3 "$C_DIVERGE/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Cambio divergente');"
r_head_before="$(remote_head "$C_DIVERGE")"
c_head_before="$(git_iso -C "$C_DIVERGE/clone" rev-parse HEAD)"
board_hash_before="$(file_sha "$C_DIVERGE/clone/board.sql")"
rc=0
run_sync "$C_DIVERGE" >/dev/null 2>&1 || rc=$?
check "divergencia real: sale distinto de 0" [ "$rc" -ne 0 ]
check "divergencia real: no altera HEAD remoto" [ "$(remote_head "$C_DIVERGE")" = "$r_head_before" ]
check "divergencia real: no altera HEAD del clon local" [ "$(git_iso -C "$C_DIVERGE/clone" rev-parse HEAD)" = "$c_head_before" ]
check "divergencia real: no toca board.sql del clon local" [ "$(file_sha "$C_DIVERGE/clone/board.sql")" = "$board_hash_before" ]
check "divergencia real: emite notificación" [ "$(notify_count "$C_DIVERGE")" -eq 1 ]

# 4c. HEAD suelto sin commits propios: reengancha a main y sube.
C_DETACHED="$(setup_case detached)"
git_iso -C "$C_DETACHED/clone" checkout --quiet --detach HEAD
sqlite3 "$C_DETACHED/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Tras HEAD suelto');"
rc=0
run_sync "$C_DETACHED" >/dev/null 2>&1 || rc=$?
check "HEAD suelto sin commits propios: sale con 0 (auto-repara)" [ "$rc" -eq 0 ]
check "HEAD suelto sin commits propios: reengancha a main" \
  [ "$(git_iso -C "$C_DETACHED/clone" symbolic-ref --short HEAD)" = "main" ]
check "HEAD suelto sin commits propios: remoto contiene el cambio local" \
  remote_board_has "$C_DETACHED" "Tras HEAD suelto"
check "HEAD suelto sin commits propios: no emite notificación" [ "$(notify_count "$C_DETACHED")" -eq 0 ]

# 4d. HEAD suelto con commits propios: frena.
C_DETACHED_OWN="$(setup_case detached-own)"
printf '%s\n' '-- commit propio en detached' >> "$C_DETACHED_OWN/clone/board.sql"
git_iso -C "$C_DETACHED_OWN/clone" commit -aqm "own detached commit"
git_iso -C "$C_DETACHED_OWN/clone" checkout --quiet --detach HEAD
sqlite3 "$C_DETACHED_OWN/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Detached propio');"
r_head_before="$(remote_head "$C_DETACHED_OWN")"
c_head_before="$(git_iso -C "$C_DETACHED_OWN/clone" rev-parse HEAD)"
board_hash_before="$(file_sha "$C_DETACHED_OWN/clone/board.sql")"
rc=0
run_sync "$C_DETACHED_OWN" >/dev/null 2>&1 || rc=$?
check "HEAD suelto con commits propios: sale distinto de 0" [ "$rc" -ne 0 ]
check "HEAD suelto con commits propios: no altera HEAD remoto" [ "$(remote_head "$C_DETACHED_OWN")" = "$r_head_before" ]
check "HEAD suelto con commits propios: no altera HEAD del clon local" \
  [ "$(git_iso -C "$C_DETACHED_OWN/clone" rev-parse HEAD)" = "$c_head_before" ]
check "HEAD suelto con commits propios: no toca board.sql del clon local" \
  [ "$(file_sha "$C_DETACHED_OWN/clone/board.sql")" = "$board_hash_before" ]
check "HEAD suelto con commits propios: emite notificación" [ "$(notify_count "$C_DETACHED_OWN")" -eq 1 ]

# --- 5. Clon a medias (rebase, stash, board.sql sin commitear) ----------------
# 5a. Rebase en curso
C_REBASE="$(setup_case rebase)"
mkdir -p "$C_REBASE/clone/.git/rebase-merge"
sqlite3 "$C_REBASE/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Con rebase');"
r_head_before="$(remote_head "$C_REBASE")"
c_head_before="$(git_iso -C "$C_REBASE/clone" rev-parse HEAD)"
rc=0
run_sync "$C_REBASE" >/dev/null 2>&1 || rc=$?
check_rebase_untouched() {
  [[ "$(remote_head "$C_REBASE")" == "$r_head_before" ]] &&
    [[ "$(git_iso -C "$C_REBASE/clone" rev-parse HEAD)" == "$c_head_before" ]] &&
    [[ -d "$C_REBASE/clone/.git/rebase-merge" ]]
}
check "clon a medias (rebase): sale distinto de 0" [ "$rc" -ne 0 ]
check "clon a medias (rebase): no toca remoto ni clon" check_rebase_untouched
check "clon a medias (rebase): emite notificación" [ "$(notify_count "$C_REBASE")" -eq 1 ]

# 5b. Stash pendiente
C_STASH="$(setup_case stash)"
printf '%s\n' '-- borrador en stash' >> "$C_STASH/clone/board.sql"
git_iso -C "$C_STASH/clone" stash push --quiet -m "wip"
sqlite3 "$C_STASH/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Con stash');"
r_head_before="$(remote_head "$C_STASH")"
rc=0
run_sync "$C_STASH" >/dev/null 2>&1 || rc=$?
check_stash_untouched() {
  [[ "$(remote_head "$C_STASH")" == "$r_head_before" ]] &&
    [[ -n "$(git_iso -C "$C_STASH/clone" stash list)" ]]
}
check "clon a medias (stash): sale distinto de 0" [ "$rc" -ne 0 ]
check "clon a medias (stash): no toca remoto y conserva el stash" check_stash_untouched
check "clon a medias (stash): emite notificación" [ "$(notify_count "$C_STASH")" -eq 1 ]

# 5c. board.sql modificado sin commitear
C_DIRTY="$(setup_case dirty)"
printf '%s\n' '-- cambio manual sin commitear' >> "$C_DIRTY/clone/board.sql"
board_hash_before="$(file_sha "$C_DIRTY/clone/board.sql")"
sqlite3 "$C_DIRTY/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Con dirty');"
r_head_before="$(remote_head "$C_DIRTY")"
rc=0
run_sync "$C_DIRTY" >/dev/null 2>&1 || rc=$?
check_dirty_untouched() {
  [[ "$(remote_head "$C_DIRTY")" == "$r_head_before" ]] &&
    [[ "$(file_sha "$C_DIRTY/clone/board.sql")" == "$board_hash_before" ]]
}
check "clon a medias (board.sql sucio): sale distinto de 0" [ "$rc" -ne 0 ]
check "clon a medias (board.sql sucio): no toca remoto ni pisa board.sql" check_dirty_untouched
check "clon a medias (board.sql sucio): emite notificación" [ "$(notify_count "$C_DIRTY")" -eq 1 ]

# --- 6. Base corrupta ---------------------------------------------------------
C_CORRUPT="$(setup_case corrupt)"
rm -f "$C_CORRUPT/store/OpenBoard.sqlite-wal" "$C_CORRUPT/store/OpenBoard.sqlite-shm"
printf 'archivo corrupto no es sqlite\n' > "$C_CORRUPT/store/OpenBoard.sqlite"
r_head_before="$(remote_head "$C_CORRUPT")"
board_hash_before="$(file_sha "$C_CORRUPT/clone/board.sql")"
rc=0
corrupt_out="$(run_sync "$C_CORRUPT" 2>&1)" || rc=$?
check_corrupt_untouched() {
  [[ "$(remote_head "$C_CORRUPT")" == "$r_head_before" ]] &&
    [[ "$(file_sha "$C_CORRUPT/clone/board.sql")" == "$board_hash_before" ]]
}
check "base corrupta: sale distinto de 0" [ "$rc" -ne 0 ]
check "base corrupta: detecta fallo de integrity_check" grep -qi 'integrity_check\|integridad' <<<"$corrupt_out"
check "base corrupta: no empuja ni altera remoto ni clon" check_corrupt_untouched
check "base corrupta: emite notificación" [ "$(notify_count "$C_CORRUPT")" -eq 1 ]

# --- 7. Clon faltante (auto-clonación) ----------------------------------------
C_NOCLONE="$(setup_case noclone)"
sqlite3 "$C_NOCLONE/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Desde clon auto');"
r_head_before="$(remote_head "$C_NOCLONE")"
auto_clone="$C_NOCLONE/nested/auto-clone"
rc=0
run_sync "$C_NOCLONE" RF_KAKU_BOARD_SYNC_DIR="$auto_clone" >/dev/null 2>&1 || rc=$?
check_noclone_pushed() {
  [[ "$(remote_head "$C_NOCLONE")" != "$r_head_before" ]] &&
    remote_board_has "$C_NOCLONE" "Desde clon auto"
}
check "clon faltante: clona automáticamente y sale con 0" [ "$rc" -eq 0 ]
check "clon faltante: creó el repositorio git en destino" [ -d "$auto_clone/.git" ]
check "clon faltante: sincronizó cambios hacia remoto" check_noclone_pushed
check "clon faltante: no emite notificación" [ "$(notify_count "$C_NOCLONE")" -eq 0 ]

# --- 8. Lock exclusivo (dos corridas simultáneas) -----------------------------
C_LOCK="$(setup_case lock)"
sqlite3 "$C_LOCK/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Con lock');"
commits_before="$(remote_count "$C_LOCK")"
: > "$C_LOCK/make-calls.log"

cat > "$C_LOCK/slow-make" <<'EOF'
#!/usr/bin/env bash
printf 'make-call\n' >> "${SLOW_MAKE_LOG:?}"
if [[ ! -f "${SLOW_MAKE_ENTERED:?}" ]]; then
  : > "$SLOW_MAKE_ENTERED"
  for _ in $(seq 1 100); do
    [[ -f "${SLOW_MAKE_RELEASE:?}" ]] && break
    sleep 0.05
  done
fi
exec make "$@"
EOF
chmod +x "$C_LOCK/slow-make"

run_sync "$C_LOCK" \
  RF_KAKU_BOARD_MAKE="$C_LOCK/slow-make" \
  SLOW_MAKE_LOG="$C_LOCK/make-calls.log" \
  SLOW_MAKE_ENTERED="$C_LOCK/entered" \
  SLOW_MAKE_RELEASE="$C_LOCK/release" >/dev/null 2>&1 &
pid1=$!

for _ in $(seq 1 100); do
  [[ -f "$C_LOCK/entered" ]] && break
  sleep 0.05
done

rc2=0
run_sync "$C_LOCK" \
  RF_KAKU_BOARD_MAKE="$C_LOCK/slow-make" \
  SLOW_MAKE_LOG="$C_LOCK/make-calls.log" \
  SLOW_MAKE_ENTERED="$C_LOCK/entered" \
  SLOW_MAKE_RELEASE="$C_LOCK/release" >/dev/null 2>&1 || rc2=$?

: > "$C_LOCK/release"
rc1=0
wait "$pid1" || rc1=$?

make_calls="$(wc -l < "$C_LOCK/make-calls.log" | tr -d ' ')"
commits_after="$(remote_count "$C_LOCK")"
check "lock: primera corrida sale con 0" [ "$rc1" -eq 0 ]
check "lock: segunda corrida simultánea sale con 0 sin error" [ "$rc2" -eq 0 ]
check "lock: solo una corrida avanza (make invocado 1 vez)" [ "$make_calls" -eq 1 ]
check "lock: solo se crea 1 commit en remoto" [ "$commits_after" -eq $((commits_before + 1)) ]
check "lock: no emite notificación" [ "$(notify_count "$C_LOCK")" -eq 0 ]

# --- 9. Aviso deduplicado y recuperación tras corrida sana --------------------
C_DEDUP="$(setup_case dedup)"
printf '%s\n' '-- sucio 1' >> "$C_DEDUP/clone/board.sql"
rc=0; run_sync "$C_DEDUP" >/dev/null 2>&1 || rc=$?
check "aviso deduplicado: primer fallo sale distinto de 0" [ "$rc" -ne 0 ]
check "aviso deduplicado: primer fallo notifica 1 vez" [ "$(notify_count "$C_DEDUP")" -eq 1 ]

rc=0; run_sync "$C_DEDUP" >/dev/null 2>&1 || rc=$?
check "aviso deduplicado: segundo fallo igual sale distinto de 0" [ "$rc" -ne 0 ]
check "aviso deduplicado: segundo fallo igual no repite notificación" [ "$(notify_count "$C_DEDUP")" -eq 1 ]

git_iso -C "$C_DEDUP/clone" checkout -- board.sql
rc=0; run_sync "$C_DEDUP" >/dev/null 2>&1 || rc=$?
check "aviso deduplicado: tras resolver, corrida sana sale con 0" [ "$rc" -eq 0 ]
check "aviso deduplicado: corrida sana no agrega notificación" [ "$(notify_count "$C_DEDUP")" -eq 1 ]

printf '%s\n' '-- sucio 2' >> "$C_DEDUP/clone/board.sql"
rc=0; run_sync "$C_DEDUP" >/dev/null 2>&1 || rc=$?
check "aviso deduplicado: al reaparecer el problema vuelve a fallar" [ "$rc" -ne 0 ]
check "aviso deduplicado: al reaparecer el problema vuelve a notificar (total=2)" [ "$(notify_count "$C_DEDUP")" -eq 2 ]

# 9b. Aviso no entregado (ej. linger sin daemon de notificaciones) no debe silenciar futuros avisos
C_LINGER_ALERT="$(setup_case linger-alert)"
printf '%s\n' '-- sucio sin daemon' >> "$C_LINGER_ALERT/clone/board.sql"
rc=0; run_sync "$C_LINGER_ALERT" FAKE_NOTIFY_RC=1 >/dev/null 2>&1 || rc=$?
check "aviso bajo linger: fallo con notify-send no disponible sale distinto de 0" [ "$rc" -ne 0 ]
check "aviso bajo linger: no registra entrega fallida" [ "$(notify_count "$C_LINGER_ALERT")" -eq 0 ]
rc=0; run_sync "$C_LINGER_ALERT" FAKE_NOTIFY_RC=0 >/dev/null 2>&1 || rc=$?
check "aviso bajo linger: cuando el daemon vuelve, sí entrega la notificación" [ "$(notify_count "$C_LINGER_ALERT")" -eq 1 ]
rc=0; run_sync "$C_LINGER_ALERT" FAKE_NOTIFY_RC=0 >/dev/null 2>&1 || rc=$?
check "aviso bajo linger: tras entrega exitosa sí deduplica" [ "$(notify_count "$C_LINGER_ALERT")" -eq 1 ]

# --- 10. Sin prompts (git y ssh sin terminal) ---------------------------------
C_SSH="$(setup_case ssh)"
mkdir -p "$C_SSH/sshbin"
: > "$C_SSH/ssh.log"
cat > "$C_SSH/sshbin/ssh" <<'EOF'
#!/usr/bin/env bash
{
  printf 'GIT_TERMINAL_PROMPT=%s\n' "${GIT_TERMINAL_PROMPT:-}"
  printf 'GIT_ASKPASS=%s\n' "${GIT_ASKPASS:-}"
  printf 'SSH_ASKPASS=%s\n' "${SSH_ASKPASS:-}"
  printf 'SSH_ASKPASS_REQUIRE=%s\n' "${SSH_ASKPASS_REQUIRE:-}"
  printf 'GCM_INTERACTIVE=%s\n' "${GCM_INTERACTIVE:-}"
  printf 'ARGS=%s\n' "$*"
} >> "${FAKE_SSH_LOG:?}"
exit 255
EOF
chmod +x "$C_SSH/sshbin/ssh"
git_iso -C "$C_SSH/clone" remote set-url origin "ssh://git@invalid.example.test/rf-2027/kaku-board-data.git"

rc=0
timeout 10 env \
  HOME="$TEST_HOME" \
  GIT_CONFIG_GLOBAL="$TEST_GITCONFIG" \
  GIT_CONFIG_NOSYSTEM=1 \
  XDG_RUNTIME_DIR="$C_SSH/runtime" \
  PATH="$C_SSH/sshbin:$PATH" \
  FAKE_SSH_LOG="$C_SSH/ssh.log" \
  FAKE_NOTIFY_LOG="$C_SSH/notify.log" \
  RF_KAKU_BOARD_STORE="$C_SSH/store/OpenBoard.sqlite" \
  RF_KAKU_BOARD_SYNC_DIR="$C_SSH/clone" \
  RF_KAKU_BOARD_REPO_URL="ssh://git@invalid.example.test/rf-2027/kaku-board-data.git" \
  RF_KAKU_BOARD_STATE_DIR="$C_SSH/state" \
  RF_KAKU_BOARD_LOCK="$C_SSH/runtime/rf-kaku-board-sync.lock" \
  RF_KAKU_BOARD_SNAPSHOT_DIR="$C_SSH/snapshots" \
  RF_KAKU_BOARD_NOTIFY="$FAKE_BIN/notify-send" \
  "$SYNC_BIN" </dev/null >/dev/null 2>&1 || rc=$?

check_ssh_fast_fail() { [[ "$rc" -ne 0 && "$rc" -ne 124 ]]; }
check_ssh_no_askpass() {
  grep -Fxq 'SSH_ASKPASS_REQUIRE=never' "$C_SSH/ssh.log" &&
    grep -Fxq 'GCM_INTERACTIVE=never' "$C_SSH/ssh.log"
}
check "sin prompts: falla rápido sin colgarse (rc!=0 y rc!=124)" check_ssh_fast_fail
check "sin prompts: exporta GIT_TERMINAL_PROMPT=0" grep -Fxq 'GIT_TERMINAL_PROMPT=0' "$C_SSH/ssh.log"
check "sin prompts: pasa BatchMode=yes a ssh" grep -Fq 'BatchMode=yes' "$C_SSH/ssh.log"
check "sin prompts: desactiva askpass y GCM interactivo" check_ssh_no_askpass
check "sin prompts: emite notificación tras fallar fetch" [ "$(notify_count "$C_SSH")" -eq 1 ]

# --- 11. Notificador ausente no rompe el script -------------------------------
C_NONOTIFY="$(setup_case nonotify)"
rm -f "$C_NONOTIFY/store/OpenBoard.sqlite"
rc=0
nonotify_err="$(run_sync "$C_NONOTIFY" RF_KAKU_BOARD_NOTIFY="/nonexistent/notify-send" 2>&1)" || rc=$?
check_nonotify_clean() { [[ "$rc" -eq 1 ]] && ! grep -qi 'notify-send' <<<"$nonotify_err"; }
check "notificador ausente: sale con 1 limpio sin error de notify-send" check_nonotify_clean

# --- 11b. Base vacía: no sube, remoto intacto --------------------------------
C_EMPTY="$(setup_case empty)"
sqlite3 "$C_EMPTY/store/OpenBoard.sqlite" "DELETE FROM projects; DELETE FROM tasks;"
head_before="$(remote_head "$C_EMPTY")"
rc=0
empty_sync_out="$(run_sync "$C_EMPTY" 2>&1)" || rc=$?
check "sync base vacía: sale distinto de 0" [ "$rc" -ne 0 ]
check "sync base vacía: reporta store-empty" grep -Fq 'store-empty' <<< "$empty_sync_out"
check "sync base vacía: remote_head igual" [ "$(remote_head "$C_EMPTY")" = "$head_before" ]
check "sync base vacía: emite notificación" [ "$(notify_count "$C_EMPTY")" -eq 1 ]

# --- 11c. Caída >50% frena; --allow-drop pasa una vez ------------------------
C_DROP="$(setup_case drop)"
for i in $(seq 2 10); do
  sqlite3 "$C_DROP/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('T$i');"
done
rc=0
run_sync "$C_DROP" >/dev/null 2>&1 || rc=$?
check "poblar 10 tareas: sale con 0" [ "$rc" -eq 0 ]
sqlite3 "$C_DROP/store/OpenBoard.sqlite" "DELETE FROM tasks WHERE id > 4;"
head_before="$(remote_head "$C_DROP")"
rc=0
drop_out="$(run_sync "$C_DROP" 2>&1)" || rc=$?
check "caída >50%: sale distinto de 0" [ "$rc" -ne 0 ]
check "caída >50%: reporta large-drop" grep -Fq 'large-drop' <<< "$drop_out"
check "caída >50%: remote_head igual" [ "$(remote_head "$C_DROP")" = "$head_before" ]

printf 'si\n' | env \
  HOME="$TEST_HOME" \
  RF_KAKU_BOARD_STATE_DIR="$C_DROP/state" \
  "$SYNC_BIN" --allow-drop >/dev/null
check "--allow-drop: crea archivo de un solo uso" [ -f "$C_DROP/state/allow-drop" ]
rc=0
run_sync "$C_DROP" >/dev/null 2>&1 || rc=$?
check "caída >50% con --allow-drop: sale con 0" [ "$rc" -eq 0 ]
check "caída >50% con --allow-drop: remote_head cambió" [ "$(remote_head "$C_DROP")" != "$head_before" ]
check "caída >50% con --allow-drop: borra el archivo de permiso" [ ! -f "$C_DROP/state/allow-drop" ]

# --- 11d. Caída menor al 50%: sube -------------------------------------------
C_SMALL="$(setup_case smalldrop)"
for i in $(seq 2 10); do
  sqlite3 "$C_SMALL/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('T$i');"
done
rc=0
run_sync "$C_SMALL" >/dev/null 2>&1 || rc=$?
check "poblar 10 tareas (caída menor): sale con 0" [ "$rc" -eq 0 ]
sqlite3 "$C_SMALL/store/OpenBoard.sqlite" "DELETE FROM tasks WHERE id > 8;"
head_before="$(remote_head "$C_SMALL")"
rc=0
run_sync "$C_SMALL" >/dev/null 2>&1 || rc=$?
check "caída menor: sale con 0" [ "$rc" -eq 0 ]
check "caída menor: remote_head cambió" [ "$(remote_head "$C_SMALL")" != "$head_before" ]

# --- 11e. origin con slug viejo: aviso ---------------------------------------
C_SLUG="$(setup_case oldslug)"
git_iso -C "$C_SLUG/clone" remote set-url origin "git@github.com:robert-flo/kaku-board-data.git"
rc=0
slug_out="$(run_sync "$C_SLUG" 2>&1)" || rc=$?
check "slug viejo: avisa robert-flo" grep -Fq 'robert-flo/kaku-board-data' <<< "$slug_out"

# --- 11f. Wrapper MCP --------------------------------------------------------
check "wrapper MCP existe y es ejecutable" [ -x "$MCP_BIN" ]
mcp_dir="$WORK/mcp-wrap"
mkdir -p "$mcp_dir" "$mcp_dir/bin"
cat > "$mcp_dir/bin/kaku-board" <<'EOF'
#!/usr/bin/env bash
printf 'launched %s\n' "$*" >> "${FAKE_MCP_LOG:?}"
EOF
chmod +x "$mcp_dir/bin/kaku-board"
: > "$mcp_dir/mcp.log"
mcp_rc=0
mcp_err="$(PATH="$mcp_dir/bin:$PATH" FAKE_MCP_LOG="$mcp_dir/mcp.log" OPENBOARD_STORE="$mcp_dir/missing.sqlite" KAKU_BOARD_BIN="$mcp_dir/bin/kaku-board" "$MCP_BIN" mcp 2>&1)" || mcp_rc=$?
mcp_missing_ok() {
  [[ "$mcp_rc" -ne 0 && ! -e "$mcp_dir/missing.sqlite" && ! -s "$mcp_dir/mcp.log" ]]
}
check "wrapper MCP (sync test): store ausente no lanza ni crea archivo" mcp_missing_ok

# --- 12. Hook de chezmoi: guardas estáticas y renderizado ---------------------
check_hook_no_home() { [[ -f "$HOOK_TMPL" ]] && ! grep -Fq '/home/' "$HOOK_TMPL"; }
check_hook_hash_trigger() {
  [[ -f "$HOOK_TMPL" ]] &&
    grep -Fq 'dot_local/bin/executable_rf-kaku-board-sync' "$HOOK_TMPL" &&
    grep -Fq 'sha256sum' "$HOOK_TMPL"
}

check "hook: run_onchange_after_kaku-board-sync-install.sh.tmpl existe y es ejecutable" [ -x "$HOOK_TMPL" ]
check "hook: sin rutas /home/<user> codificadas en plantilla" check_hook_no_home
check "hook: incluye hash trigger de executable_rf-kaku-board-sync" check_hook_hash_trigger

HOOK_RENDERED="$WORK/hook-niri.sh"
if [[ -f "$HOOK_TMPL" ]]; then
  chezmoi execute-template --source="$REPO_ROOT" \
    --override-data '{"chezmoi":{"username":"niri","homeDir":"/tmp/fakehome-kaku"}}' \
    < "$HOOK_TMPL" > "$HOOK_RENDERED"
  chmod +x "$HOOK_RENDERED"

  check_rendered_no_placeholders() { ! grep -Fq '{{' "$HOOK_RENDERED"; }
  check_rendered_no_home() { ! grep -Fq '/home/' "$HOOK_RENDERED"; }
  check_rendered_shebang() { [[ "$(head -n 1 "$HOOK_RENDERED")" == '#!/usr/bin/env bash' ]]; }

  check "hook renderizado (niri): sin placeholders de plantilla" check_rendered_no_placeholders
  check "hook renderizado (niri): sin rutas /home/<user>" check_rendered_no_home
  check "hook renderizado (niri): inicia con shebang bash" check_rendered_shebang
  check "hook renderizado (niri): pasa bash -n" bash -n "$HOOK_RENDERED"
  if command -v shellcheck >/dev/null 2>&1; then
    check "hook renderizado (niri): pasa shellcheck" shellcheck "$HOOK_RENDERED"
  fi

  for excluded_user in guest sandbox; do
    chezmoi execute-template --source="$REPO_ROOT" \
      --override-data "{\"chezmoi\":{\"username\":\"$excluded_user\",\"homeDir\":\"/tmp/fakehome-kaku\"}}" \
      < "$HOOK_TMPL" > "$WORK/hook-$excluded_user.sh"
    check "hook renderizado ($excluded_user): pasa bash -n" bash -n "$WORK/hook-$excluded_user.sh"
    check "hook renderizado ($excluded_user): sale inmediatamente con exit 0" \
      grep -Fxq 'exit 0' "$WORK/hook-$excluded_user.sh"
  done
else
  fail "hook renderizado (niri): falta $HOOK_TMPL"
fi

# --- 13. Hook en sandbox (bus activo, idempotente, headless, no-dueño) --------
if [[ -x "$HOOK_RENDERED" ]]; then
  HOOK_FAKEBIN="$WORK/hook-fakebin"
  mkdir -p "$HOOK_FAKEBIN"

  cat > "$HOOK_FAKEBIN/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_SYSTEMCTL_LOG:?}"
exit "${FAKE_SYSTEMCTL_RC:-0}"
EOF

  cat > "$HOOK_FAKEBIN/loginctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_LOGINCTL_LOG:?}"
if [[ "${1:-}" == "show-user" ]]; then
  cat "${FAKE_LINGER_STATE:?}"
  exit 0
fi
if [[ "${1:-}" == "enable-linger" ]]; then
  if [[ "${FAKE_LOGINCTL_ENABLE_RC:-0}" -ne 0 ]]; then
    exit "${FAKE_LOGINCTL_ENABLE_RC}"
  fi
  printf 'yes\n' > "${FAKE_LINGER_STATE:?}"
  exit 0
fi
exit 0
EOF
  chmod +x "$HOOK_FAKEBIN/systemctl" "$HOOK_FAKEBIN/loginctl"

  run_hook() {
    local sb="$1"
    shift
    mkdir -p "$sb/store"
    if [[ ! -f "$sb/store/OpenBoard.sqlite" ]]; then
      sqlite3 "$sb/store/OpenBoard.sqlite" \
        "CREATE TABLE projects(id INTEGER PRIMARY KEY, name TEXT); INSERT INTO projects(name) VALUES ('P');"
    fi
    env \
      FAKE_SYSTEMCTL_LOG="$sb/systemctl.log" \
      FAKE_LOGINCTL_LOG="$sb/loginctl.log" \
      FAKE_LINGER_STATE="$sb/linger.state" \
      RF_KAKU_BOARD_SYNC_HOME="$sb/home" \
      RF_KAKU_BOARD_SYNC_OWNER="niri" \
      RF_KAKU_BOARD_SYNC_USER="niri" \
      RF_KAKU_BOARD_SYNC_SYSTEMCTL="$HOOK_FAKEBIN/systemctl" \
      RF_KAKU_BOARD_SYNC_LOGINCTL="$HOOK_FAKEBIN/loginctl" \
      RF_KAKU_BOARD_STORE="$sb/store/OpenBoard.sqlite" \
      "$@" \
      bash "$HOOK_RENDERED"
  }

  # 13a. Bus systemd --user activo (usuario dueño: niri)
  SB_ACTIVE="$WORK/sb-active"
  mkdir -p "$SB_ACTIVE/home/.local/bin"
  : > "$SB_ACTIVE/systemctl.log"
  : > "$SB_ACTIVE/loginctl.log"
  printf 'no\n' > "$SB_ACTIVE/linger.state"

  rc=0
  run_hook "$SB_ACTIVE" >/dev/null || rc=$?

  SVC_FILE="$SB_ACTIVE/home/.config/systemd/user/rf-kaku-board-sync.service"
  TMR_FILE="$SB_ACTIVE/home/.config/systemd/user/rf-kaku-board-sync.timer"
  TMR_LINK="$SB_ACTIVE/home/.config/systemd/user/timers.target.wants/rf-kaku-board-sync.timer"

  check_service_content() {
    [[ -f "$SVC_FILE" ]] &&
      grep -Fxq "ExecStart=$SB_ACTIVE/home/.local/bin/rf-kaku-board-sync" "$SVC_FILE" &&
      grep -Fxq "ConditionPathExists=$SB_ACTIVE/home/.local/bin/rf-kaku-board-sync" "$SVC_FILE" &&
      grep -Fxq "Type=oneshot" "$SVC_FILE" &&
      ! grep -Fq "OnFailure=" "$SVC_FILE" &&
      ! grep -Fq "/home/niri" "$SVC_FILE"
  }
  check_timer_content() {
    [[ -f "$TMR_FILE" ]] &&
      grep -Fxq "OnCalendar=hourly" "$TMR_FILE" &&
      grep -Fxq "Persistent=true" "$TMR_FILE" &&
      grep -Eq "^RandomizedDelaySec=" "$TMR_FILE" &&
      grep -Fxq "Unit=rf-kaku-board-sync.service" "$TMR_FILE" &&
      grep -Fxq "WantedBy=timers.target" "$TMR_FILE"
  }
  check_timer_symlink() {
    [[ -L "$TMR_LINK" && "$(readlink "$TMR_LINK")" == "../rf-kaku-board-sync.timer" ]]
  }

  check "hook en sandbox (bus activo): sale con 0" [ "$rc" -eq 0 ]
  check "hook en sandbox (bus activo): escribe rf-kaku-board-sync.service válido sin OnFailure ni /home/niri" check_service_content
  check "hook en sandbox (bus activo): escribe rf-kaku-board-sync.timer horario persistente" check_timer_content
  check "hook en sandbox (bus activo): crea symlink en timers.target.wants" check_timer_symlink
  check "hook en sandbox (bus activo): ejecuta systemctl --user daemon-reload" \
    grep -Fxq -- '--user daemon-reload' "$SB_ACTIVE/systemctl.log"
  check "hook en sandbox (bus activo): ejecuta systemctl --user enable --now rf-kaku-board-sync.timer" \
    grep -Fxq -- '--user enable --now rf-kaku-board-sync.timer' "$SB_ACTIVE/systemctl.log"
  check "hook en sandbox (bus activo): activa linger para niri" \
    grep -Fxq -- 'enable-linger niri' "$SB_ACTIVE/loginctl.log"

  # 13b. Idempotente: segunda corrida no altera unidades ni vuelve a invocar enable-linger
  svc_sha_before="$(file_sha "$SVC_FILE")"
  tmr_sha_before="$(file_sha "$TMR_FILE")"
  : > "$SB_ACTIVE/systemctl.log"
  : > "$SB_ACTIVE/loginctl.log"

  rc=0
  run_hook "$SB_ACTIVE" >/dev/null || rc=$?

  check_idempotent_units() {
    [[ "$(file_sha "$SVC_FILE")" == "$svc_sha_before" ]] &&
      [[ "$(file_sha "$TMR_FILE")" == "$tmr_sha_before" ]] &&
      [[ -L "$TMR_LINK" && "$(readlink "$TMR_LINK")" == "../rf-kaku-board-sync.timer" ]]
  }
  check_no_repeat_linger() { ! grep -Fq 'enable-linger' "$SB_ACTIVE/loginctl.log"; }

  check "idempotente: segunda corrida sale con 0" [ "$rc" -eq 0 ]
  check "idempotente: conserva unidades y symlink idénticos" check_idempotent_units
  check "idempotente: no vuelve a llamar enable-linger cuando linger ya es yes" check_no_repeat_linger

  # 13c. Modo headless (systemctl --user falla con 1)
  SB_HEADLESS="$WORK/sb-headless"
  mkdir -p "$SB_HEADLESS/home/.local/bin"
  : > "$SB_HEADLESS/systemctl.log"
  : > "$SB_HEADLESS/loginctl.log"
  printf 'no\n' > "$SB_HEADLESS/linger.state"

  rc=0
  run_hook "$SB_HEADLESS" FAKE_SYSTEMCTL_RC=1 >/dev/null || rc=$?

  check_headless_files() {
    [[ -f "$SB_HEADLESS/home/.config/systemd/user/rf-kaku-board-sync.service" ]] &&
      [[ -f "$SB_HEADLESS/home/.config/systemd/user/rf-kaku-board-sync.timer" ]] &&
      [[ -L "$SB_HEADLESS/home/.config/systemd/user/timers.target.wants/rf-kaku-board-sync.timer" ]] &&
      [[ "$(readlink "$SB_HEADLESS/home/.config/systemd/user/timers.target.wants/rf-kaku-board-sync.timer")" == "../rf-kaku-board-sync.timer" ]]
  }
  check "hook en sandbox (headless): sale con 0 sin bus systemd --user" [ "$rc" -eq 0 ]
  check "hook en sandbox (headless): escribe unidades y symlink en disco" check_headless_files
  check "hook en sandbox (headless): activa linger para niri" \
    grep -Fxq -- 'enable-linger niri' "$SB_HEADLESS/loginctl.log"

  # 13d. Usuarios que no son dueños del tablero (niri-classic, rollo)
  for other_user in niri-classic rollo; do
    SB_OTHER="$WORK/sb-other-$other_user"
    mkdir -p "$SB_OTHER/home"
    : > "$SB_OTHER/systemctl.log"
    : > "$SB_OTHER/loginctl.log"
    printf 'no\n' > "$SB_OTHER/linger.state"

    rc=0
    run_hook "$SB_OTHER" RF_KAKU_BOARD_SYNC_USER="$other_user" >/dev/null || rc=$?

    check_other_untouched() {
      [[ ! -e "$SB_OTHER/home/.config/systemd/user/rf-kaku-board-sync.service" ]] &&
        [[ ! -e "$SB_OTHER/home/.config/systemd/user/rf-kaku-board-sync.timer" ]] &&
        [[ ! -s "$SB_OTHER/systemctl.log" ]] &&
        [[ ! -s "$SB_OTHER/loginctl.log" ]]
    }
    check "hook en sandbox (no-dueño $other_user): sale con 0" [ "$rc" -eq 0 ]
    check "hook en sandbox (no-dueño $other_user): no escribe unidades ni llama systemctl/loginctl" check_other_untouched
  done

  # 13e. Fallo al habilitar linger: avisa en normal (rc=0) y falla en RF_APPLY_FULL=1 (rc!=0)
  SB_LINGER_FAIL="$WORK/sb-linger-fail"
  mkdir -p "$SB_LINGER_FAIL/home"
  : > "$SB_LINGER_FAIL/systemctl.log"
  : > "$SB_LINGER_FAIL/loginctl.log"
  printf 'no\n' > "$SB_LINGER_FAIL/linger.state"

  # Usar PATH sin sudo para verificar el fallback sin privilegios
  NO_SUDO_PATH="$WORK/nosudo-bin"
  mkdir -p "$NO_SUDO_PATH"
  for bin in bash cat ln mkdir printf dirname rm mktemp sqlite3 date find sed; do
    ln -sfn "$(command -v "$bin")" "$NO_SUDO_PATH/$bin"
  done

  rc=0
  run_hook "$SB_LINGER_FAIL" PATH="$NO_SUDO_PATH" FAKE_LOGINCTL_ENABLE_RC=1 RF_APPLY_FULL=0 >/dev/null 2>&1 || rc=$?
  check "hook en sandbox (fallo linger, RF_APPLY_FULL=0): avisa y sale con 0" [ "$rc" -eq 0 ]

  rc=0
  run_hook "$SB_LINGER_FAIL" PATH="$NO_SUDO_PATH" FAKE_LOGINCTL_ENABLE_RC=1 RF_APPLY_FULL=1 >/dev/null 2>&1 || rc=$?
  check "hook en sandbox (fallo linger, RF_APPLY_FULL=1): falla con rc!=0" [ "$rc" -ne 0 ]

  # 13f. Base vacía: instala unidades pero no activa el timer
  SB_EMPTY="$WORK/sb-empty"
  mkdir -p "$SB_EMPTY/home" "$SB_EMPTY/store"
  : > "$SB_EMPTY/systemctl.log"
  : > "$SB_EMPTY/loginctl.log"
  printf 'no\n' > "$SB_EMPTY/linger.state"
  sqlite3 "$SB_EMPTY/store/OpenBoard.sqlite" \
    "CREATE TABLE projects(id INTEGER PRIMARY KEY); CREATE TABLE tasks(id INTEGER PRIMARY KEY);"
  rc=0
  empty_out="$(run_hook "$SB_EMPTY" 2>&1)" || rc=$?
  check "instalador con base vacía: sale con 0" [ "$rc" -eq 0 ]
  check "instalador con base vacía: escribe unidades" \
    [ -f "$SB_EMPTY/home/.config/systemd/user/rf-kaku-board-sync.timer" ]
  check "instalador con base vacía: no crea symlink de timers.target.wants" \
    [ ! -e "$SB_EMPTY/home/.config/systemd/user/timers.target.wants/rf-kaku-board-sync.timer" ]
  empty_timer_not_enabled() {
    ! grep -Fq 'enable --now rf-kaku-board-sync.timer' "$SB_EMPTY/systemctl.log"
  }
  check "instalador con base vacía: no hace enable --now" empty_timer_not_enabled
  check "instalador con base vacía: avisa que queda desactivado" \
    grep -Fiq 'desactivado' <<< "$empty_out"
fi

# --- 14. Matriz de perfiles (coincide con kaku-board-data.sh) -----------------
: > "$WORK/chezmoi.toml"

managed_list() {
  local profile="$1" user="$2" kind="$3"
  CHEZMOI_PROFILE="$profile" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/chezmoi.toml" \
    --persistent-state="$WORK/state-${profile}-${user}.boltdb" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$WORK/h-${profile}-${user}\"}}" \
    --include="$kind" -p relative
}

check_profile_included() {
  local files scripts
  files="$(managed_list "$1" "$2" files)"
  scripts="$(managed_list "$1" "$2" scripts)"
  grep -Fxq "kaku-board-data.sh" <<<"$scripts" &&
    grep -Fxq "kaku-board-sync-install.sh" <<<"$scripts" &&
    grep -Fxq ".local/bin/rf-kaku-board-sync" <<<"$files" &&
    grep -Fxq ".local/bin/rf-kaku-board-mcp" <<<"$files"
}

check_profile_excluded() {
  local files scripts
  files="$(managed_list "$1" "$2" files)"
  scripts="$(managed_list "$1" "$2" scripts)"
  ! grep -Fxq "kaku-board-data.sh" <<<"$scripts" &&
    ! grep -Fxq "kaku-board-sync-install.sh" <<<"$scripts" &&
    ! grep -Fxq ".local/bin/rf-kaku-board-sync" <<<"$files" &&
    ! grep -Fxq ".local/bin/rf-kaku-board-mcp" <<<"$files"
}

for pair in "clavis:niri" "omarchy:rollo" "nyxuri:nyxuri"; do
  p="${pair%%:*}"; u="${pair##*:}"
  check "perfiles: $p ($u) incluye rf-kaku-board-sync + hook igual que kaku-board-data.sh" \
    check_profile_included "$p" "$u"
done

for pair in "clavis-upstream:niri-upstream" "clavis:guest" "clavis:sandbox" "omarchy:guest" "omarchy:sandbox"; do
  p="${pair%%:*}"; u="${pair##*:}"
  check "perfiles: $p ($u) excluye rf-kaku-board-sync + hook igual que kaku-board-data.sh" \
    check_profile_excluded "$p" "$u"
done

# --- 15. Documentación en AGENTS.md -------------------------------------------
check "AGENTS.md documenta rf-kaku-board-sync" \
  grep -Fq 'rf-kaku-board-sync' "$AGENTS_DOC"
check "AGENTS.md documenta rf-kaku-board-sync.timer" \
  grep -Fq 'rf-kaku-board-sync.timer' "$AGENTS_DOC"
check "AGENTS.md documenta run_onchange_after_kaku-board-sync-install.sh.tmpl" \
  grep -Fq 'run_onchange_after_kaku-board-sync-install.sh.tmpl' "$AGENTS_DOC"
check "AGENTS.md documenta scripts/tests/test-kaku-board-sync.sh" \
  grep -Fq 'scripts/tests/test-kaku-board-sync.sh' "$AGENTS_DOC"
check "AGENTS.md documenta cómo desactivar el timer" \
  grep -Fq 'systemctl --user disable --now rf-kaku-board-sync.timer' "$AGENTS_DOC"
check "AGENTS.md documenta auto-reparación con fast-forward" \
  grep -Fq 'fast-forward' "$AGENTS_DOC"
check "AGENTS.md documenta reenganche de HEAD suelto sin commits propios" \
  grep -Fq 'HEAD está suelto sin commits propios' "$AGENTS_DOC"
check "AGENTS.md documenta freno solo ante conflicto real" \
  grep -Fq 'conflicto real' "$AGENTS_DOC"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

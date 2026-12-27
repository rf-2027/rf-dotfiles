# Reglas y Estándar Operativo para Agentes en rf-dotfiles

Este repositorio (`robert-flo/rf-dotfiles`) es el **Monorepo Canónico y Única Fuente de la Verdad (SSoT)** para la configuración de usuario (dotfiles), temas y manifiesto de paquetes de toda la flota de usuarios de la estación de trabajo multiusuario (`rollo`, `niri`, `niri-test`, `omarchy-test`, `nyxuri`, `nyxuri-test`) gestionado con **[Chezmoi](https://www.chezmoi.io/)**.

Rige de forma vinculante junto a las decisiones arquitectónicas formalizadas en el vault principal (ver `ADR 0001` y `ADR 0003`).

---

## 🎯 Principios Innegociables de Arquitectura

1. **Cero Re-pensamiento (Zero-Guesswork Policy):**
   - Toda configuración tiene un destino canónico predeterminado en la jerarquía de directorios. Ningún agente debe reinventar la rueda ni crear rutas alternativas o ad-hoc.
2. **Cero Contaminación Cruzada entre Perfiles:**
   - Las configuraciones específicas de un entorno de escritorio (ej. Clavis / MacTahoe) **NUNCA** deben invadir otros entornos (ej. Omarchy / Hyprland). Esto se gobierna estrictamente mediante `.chezmoiignore.tmpl`.
3. **Prohibición Absoluta de Rutas Hardcodeadas (`/home/<user>`):**
   - **NUNCA** hardcodear rutas como `/home/niri`, `/home/rollo` o `/home/omarchy` en archivos versionados.
   - **SIEMPRE** crear archivos de plantilla con sufijo `.tmpl` y utilizar la variable de Chezmoi `{{ .chezmoi.homeDir }}`.
   - Si un script auxiliar realiza transformaciones con `sed`, **DEBE** incluir obligatoriamente la barra final `/` (ej. `s|/home/niri/|$HOME/|g`) para evitar colisiones catastróficas como `/home/niri-test-test`.
4. **Manifiesto Único de Paquetes (`.chezmoidata/packages.json`):**
   - Ningún script de shell debe contener listas estáticas duplicadas de paquetes. Toda adición, remoción o actualización de paquetes del sistema se declara en `.chezmoidata/packages.json`.

---

## 🗂️ Taxonomía Canónica: Dónde Direccionar Cada Cosa

Cualquier cambio o incorporación debe ubicarse estrictamente según esta matriz:

### 1. Herramientas Comunes (Compartidas por TODOS los Usuarios)
Archivos y enlaces que deben existir idénticos en todos los perfiles del sistema:
- `dot_config/lazygit/config.yml`: Configuración canónica de Craftzdog (Delta diff renderer + Commitizen en tecla `C`).
- `dot_config/fish/`: Configuración global de la shell interactiva Fish.
- `dot_config/fish/conf.d/android.fish`: Variables globales de ruta para Android SDK y herramientas de consola.
- `dot_npmrc.tmpl`: `npm i -g` escribe en `~/.npm-global` (`prefix={{ .chezmoi.homeDir }}/.npm-global`). El npm de Arch usa prefix `/usr` y `mkdir /usr/lib/node_modules/<pkg>` falla con EACCES. `~/.npmrc` lo fija en cualquier invocación. Cubre `niri`, `niri-test` y `niri-haku` (`clavis-upstream` también gestiona `~/.npmrc` y `~/.bashrc`). El `bin` va al `PATH` en bash (`dot_bashrc.tmpl`) y zsh (`dot_config/zsh/user.zsh.tmpl`). Fish lo toma de `dot_config/fish/conf.d/npm-prefix.fish.tmpl` (usuarios `niri*` salvo `niri-upstream`). En `niri-haku` el resto de `~/.config/fish` sigue ignorado; `.chezmoiignore.tmpl` reincluye solo ese archivo. La sesión gráfica lo hereda por `dot_config/environment.d/15-npm-prefix.conf.tmpl` (`NPM_CONFIG_PREFIX={{ .chezmoi.homeDir }}/.npm-global`; `environment.d` no expande especificadores, así que `%h` quedaría literal). Prueba: `scripts/tests/test-npm-prefix.sh`.
- `dot_config/environment.d/25-gh-git-config.conf`, `dot_zshenv`, `dot_bashrc.tmpl` y `dot_config/fish/conf.d/rf-common.fish`: **gh y git siguen viendo la config de `~/.config` aunque `XDG_CONFIG_HOME` esté redirigido** (los agentes de T3 Code lo apuntan a `~/.t3/opencode-subq`, y entonces `gh` no encontraba `~/.config/gh/hosts.yml` y decía «no autenticado»). `GH_CONFIG_DIR={{ .chezmoi.homeDir }}/.config/gh` y `GIT_CONFIG_GLOBAL={{ .chezmoi.homeDir }}/.config/git/config` se exportan en la sesión (`environment.d`, plantilla con la home absoluta porque `environment.d` no expande `%h`) y se repiten en bash, fish y zsh (con `${VAR:-default}` en bash/zsh para no pisar un valor explícito, más una reparación de valores heredados que empiecen por el `%h` literal); sin redirección apuntan a lo mismo que ya usarían por defecto. Prueba: `scripts/tests/test-gh-git-config.sh`.
- `dot_config/alacritty/alacritty.toml`: Emulador de terminal común de referencia.
- `dot_fonts/` + `dot_config/ghostty/config.tmpl`: Fuentes de terminal versionadas (llegan a `~/.fonts` en todos los perfiles) y fuente por defecto de Ghostty. Hoy: **OpenMono Nerd** (`OpenMonoNerd-{Regular,Bold,Italic,BoldItalic}.ttf` + `OFL-OpenMono.txt`, de [anomalyco/openmono](https://github.com/anomalyco/openmono), OFL 1.1), activa con `font-family = OpenMono Nerd` y `font-feature = cv01` + `cv04` (cero con barra alta, g de doble piso). Operator-caska/caskabold queda comentada en el template como opción anterior.
- `run_onchange_after_install-meslo-glow.sh.tmpl`: Instala y actualiza automáticamente la familia **Meslo Glow** desde `https://github.com/alibi85/meslo-glow/releases/latest/download/MesloGlow.zip` hacia `~/.fonts/MesloGlow` (Linux) o `~/Library/Fonts/MesloGlow` (macOS) y refresca `fc-cache`. No versiona los ~30 MB en git; en ejecuciones repetidas (incluido `make apply`) consulta solo cabeceras `HEAD` (`Location` / `ETag` / `Last-Modified`) contra `.release-id` para no re-descargar si no hubo un release nuevo. Excluido en `clavis-upstream`. Prueba: `scripts/tests/test-install-meslo-glow.sh`.
- `run_onchange_after_install-skills-sync.sh.tmpl`: Instala y mantiene sincronizadas las skills globales de `robert-flo/skills` (rama `personal`) en un clon por usuario (`~/.local/share/rf-skills`), las enlaza en `~/.agents/skills/` y `~/.claude/skills/` mediante `scripts/link-skills.sh` del propio repo (preservando las skills versionadas en `dot_agents/skills/`), e instala/habilita `skills-sync.service` + `skills-sync.timer` (cada 15 min) en `~/.config/systemd/user/` (incluyendo el symlink `timers.target.wants/skills-sync.timer` para que funcione también en modo headless / `sudo -u <user> -H`). Excluido solo en `guest` y `sandbox`. Prueba: `scripts/tests/test-install-skills-sync.sh`.
- `dot_config/ravn-wt/sync.conf` + `run_onchange_after_install-repos-sync.sh.tmpl`: Configuración declarativa (`JOBS=4`, `COOLDOWN_MINUTES=10`, `FULL_SWEEP_DAYS=7`) y unidades `systemd --user` (`rf-repos-sync.service` + `rf-repos-sync.timer`, `OnStartupSec=30s` también en headless) que delegan toda la sincronización de repositorios GitHub en `/z-home-repos/{.bare,repos}` directamente a `ravn-wt sync --github --from-systemd` (`ravn-git-bare-clone >= 0.5.0`, distribuido vía `[omarchy-personal]`: descubrimiento owner+orgs vía `gh api`, caché compartido por `pushed_at` en `/z-home-repos/.ravn-wt-sync.state.json`, detección y migración O(1) de renombrados por `ravn.githubId`, cooldown compartido multiusuario, lock `flock`, paralelismo `-j 4` + colisiones secuenciales, `fetch --prune`, poda de worktrees huérfanos limpios y `merge --ff-only` seguro con ref de respaldo `refs/ravn-wt/backup/...`). Además el hook garantiza `safe.directory` para `/z`, `/zt`, `/z-drive` y `/z-home-repos` (y sus subdirectorios `/*`) en `/etc/gitconfig` (complementando `safe.directory = *` de `dot_config/git/config.tmpl`) y dispara el sync en segundo plano (`--no-block`) durante `make apply`. Excluido en `clavis-upstream`, `guest` y `sandbox`. Prueba: `scripts/tests/test-repos-sync.sh`.
- `dot_config/agy/executable_statusline.sh`: Statusline de agy (sesión, cuota Gemini, Claude/GPT y alerta de seguridad #1886). Chezmoi la deja en `~/.config/agy/statusline.sh`. Las claves del JSON siguen siendo `3p-5h` y `3p-weekly`; la línea visible dice «Claude y GPT». La 4ta línea lee `${AGY_CLI_LOG:-$HOME/.gemini/antigravity-cli/cli.log}` (una pasada `awk`) y pinta OK / escalaciones pesadas / ALERTA #1886 según 429 y `Monitor severe_internal_risks_agy FINISHED`. El hook `run_after_configure-agy-statusline.sh.tmpl` corre en cada apply y garantiza `statusLine` (y `colorScheme` por defecto) en `~/.gemini/antigravity-cli/settings.json` sin borrar el resto ni reescribir si ya coincide. Prueba: `scripts/tests/test-agy-statusline.sh`.
- `dot_grok/executable_statusline.sh`: Statusline de Grok. Chezmoi la deja en `~/.grok/statusline.sh` en todas las secciones, excepto los usuarios `guest` y `sandbox` (`.chezmoiignore.tmpl`). Muestra lo que queda de Auto, de API (modelos con nombre), del total incluido del plan y de Grok Bot, con la fecha y la hora de reinicio en 24 h. Rojo si Auto o el total quedan en 15% o menos. El hook `run_after_configure-grok-statusline.sh.tmpl` corre en cada apply y garantiza `[ui.status_line]` en `~/.grok/config.toml` sin borrar el resto ni reescribir si ya coincide; en `guest` y `sandbox` sale sin escribir. `run_after_configure-cursor-statusline.sh.tmpl` ya no instala el statusline de cursor-agent: en cada apply lo quita de `~/.cursor/cli-config.json` y de `~/.config/cursor/cli-config.json` si el comando es `~/.config/cursor/statusline.sh`, y no toca otro `statusLine`. Pruebas: `scripts/tests/test-grok-statusline.sh` y `scripts/tests/test-statusline-hooks.sh`.
- `dot_local/bin/executable_rf-android-backup` + `run_after_enable-tailscaled.sh.tmpl`: respaldo inalámbrico (Wi-Fi/Tailscale) o USB de fotos, videos y medios de todas las cuentas de WhatsApp de Android vía ADB (`android-tools`, `android-udev`, `rsync`, `openssh`, `tailscale`, `acl` declarados en `.chezmoidata/packages.json`). Reanudable, verifica tamaño exacto en bytes antes de borrar (`--move`) y fija permisos abiertos (`0777`/`0666` + ACL por defecto `rwx`) en el destino para acceso desde cualquier usuario o futura instalación. Prueba: `scripts/tests/test-android-backup.sh`.
- `dot_local/bin/executable_dots` + `dot_config/chezmoi/chezmoi.toml`: atajo rápido de usuario para aplicar `rf-dotfiles` solo a `$USER` desde cualquier directorio (`dots` hace `git pull --ff-only` en `/z/rf-dotfiles` si el árbol está limpio y corre `chezmoi apply --source=/z/rf-dotfiles`; soporta `-f`/`--force`, `-n`/`--no-pull`, `--dry-run`, `diff`, `status`, `lose`, `morning`, `safe`, `pull`, `source`). `dot_config/chezmoi/chezmoi.toml` fija `sourceDir = "/z/rf-dotfiles"` (solo cuando `/z/rf-dotfiles/.chezmoiignore.tmpl` existe; excluido en `clavis-upstream`) para que `cz apply`, `cz diff` y `cz status` apunten siempre a la copia central sin pasar `--source`. Prueba: `scripts/tests/test-dots-wrapper.sh`.
- `dot_local/bin/executable_rf-stack-update`: trae lo último de `agy` (`mise upgrade antigravity-cli`) y `opencode` (mise; lo instala si falta), `claude` (mise `claude` o `claude-code`; solo si ya está), el stack de `haku-subq-setup` (`pine`, `mira`, `takt`, `imbue-studio`, `infinitary` vía `bin/update-*.sh`; si el script no está, omite sin fallar), `dsh` (`npm -g @deepseek-ai/dsh` en `~/.npm-global`; solo si ya está), y los paquetes `cursor-bin`, `antigravity`, `grok-bot`, `zcode`, `t3code-bin`, `hermes-agent-bin`, `dsh-desktop-linux` (GitHub Releases de `ffyfox/dsh-desktop-linux` vía `pacman -U`; solo si ya está instalado), `monocode-git` (pacman; lo instala si falta), `rf-omaview` (pacman desde `[omarchy-personal]`; solo lo actualiza si está instalado) y `antigravity-ide` (AUR si no está en los repos). `atomic` se omite a propósito (`note_skip`; el timer no toca `~/.config/haku-keys/`). Si el PKGBUILD pide `openssl-3` y el `openssl` instalado es 3.x, se construye renombrando esa dependencia a `openssl`. Cualquier otra dependencia ausente no se intenta y el comando sigue. Se invoca a mano con `rf-stack-update` o `make stack-update`. En el perfil clavis, `rf-stack-update.timer` lo corre cada hora (`OnCalendar=hourly`, `OnBootSec=2min`, `Persistent=true`); notifica solo si algo cambió o falló. `make apply` no actualiza estas versiones: este comando sí. El hook `run_onchange_after_enable-rf-stack-update.sh.tmpl` hace `daemon-reload` y `enable` del timer. Pruebas: `scripts/tests/test-deepseek-harness-zcode.sh` y `scripts/tests/test-rf-stack-update-subq.sh`.
- OpenCode y MonoCode, en cualquier máquina: `run_before_00-linuxmobile-repo.sh.tmpl` deja el repo pacman `[linuxmobile]` (no duplica la sección). `monocode-git` está en `packages.personal` y el apply lo instala con pacman si falta. `run_onchange_after_install-opencode.sh.tmpl` instala `opencode` con `mise use -g opencode@latest` (node primero, igual que oxfmt y hunk). `run_after_monocode-opencode.sh.tmpl` corre en cada apply y, si MonoCode ya creó su base, fija `default_provider` en `opencode` y `binary_paths.opencode` en el shim de mise. El login de OpenCode no se versiona: vive en `~/.local/share/opencode/opencode.db`.
- Hermes Desktop: `omarchy/hermes-desktop` en `packages.json` (repo pacman `[omarchy]`) y `run_onchange_after_install-hermes-desktop.sh.tmpl` (excluido en `clavis-upstream`, `guest` y `sandbox`) delega el setup por usuario en `omarchy-install-hermes-cli --now` (idempotente por `--check`): runtime propio en `~/.hermes/hermes-agent` (checkout + venv que se autoactualiza con `hermes update`), comandos en `~/.local/bin` y tema de Omarchy como skin. Requiere los paquetes `omarchy` y `hermes-desktop` y corre como el usuario del escritorio, nunca como root; si el tema no puede aplicarse avisa sin bloquear.
- `dot_config/environment.d/t3code.conf` y `run_onchange_after_t3code-telemetry.sh.tmpl`: t3code sin telemetría. Las variables `T3CODE_TELEMETRY_ENABLED=false` y `T3CODE_OTEL_SDK_DISABLED=true` van en la sesión (`environment.d`), en `/etc/environment.d/99-t3code.conf` (todos los usuarios al próximo login) y en bash, fish y `~/.zshenv`. El script agrega `0.0.0.0 ingest.t3.codes` a `/etc/hosts` solo si todavía no está.
- `dot_config/mimeapps.list`, `dot_config/environment.d/10-default-browser.conf` y `run_onchange_after_default-browser.sh.tmpl`: **Google Chrome como navegador por defecto** (`google-chrome.desktop` para HTTP/HTTPS/HTML/XHTML/XML y `BROWSER=google-chrome-stable` coincidiendo con `Exec=` de `/usr/share/applications/google-chrome.desktop` para que `xdg-settings`, `xdg-open`, portales XDG y flujos OAuth de CLIs/apps abran Chrome). El hook refresca la sesión viva (`systemctl --user` / `dbus-update-activation-environment`) y converge `/etc/environment.d/10-default-browser.conf` de forma idempotente (sin `sudo` avisa y sale con 0 salvo `RF_APPLY_FULL=1`). `BROWSER=google-chrome-stable` se repite en bash (`dot_bashrc.tmpl`), fish (`dot_config/fish/conf.d/rf-common.fish`) y zsh (`dot_zshenv` y `dot_config/zsh/dot_zshenv`); excluido en `clavis-upstream`. `executable_niri-dotfiles-postinstall` también fija `google-chrome.desktop`. El mismo `mimeapps.list` fija `rf-omaview.desktop` como visor por defecto de imágenes, vídeo y audio (todas las entradas `image/*`, `video/*`, `audio/*` y `application/ogg`; sustituye a `imv-dir.desktop` y al `omaview.desktop` oficial, mientras `imv` sigue instalado para `quicklook.sh`). Su carpeta de destino para `M` se configura en `dot_config/rf-omaview/config.json` y el paquete se mantiene al día con `rf-stack-update`. Pruebas: `scripts/tests/test-default-browser.sh` y `scripts/tests/test-default-media-viewer.sh`.
- **Catálogo unificado de MCPs (`.chezmoidata/mcp-servers.json` + `scripts/sync-agent-mcps.py` + `run_after_configure-agent-mcps.sh.tmpl`)**: Única Fuente de la Verdad para registrar servidores MCP en múltiples clientes sin duplicar hooks por cliente. Soporta hoy **AGY/Gemini** (`~/.gemini/config/mcp_config.json`, `.mcpServers`), **Grok** (`~/.grok/config.toml`, `[mcp_servers.*]`), **Cursor** (`~/.cursor/mcp.json`, `.mcpServers`), **OpenCode** (`~/.config/opencode/opencode.json`, `.mcp.servers`) y **zaly** (`~/.config/zaly/config.json`, `mcp`); para agregar otro cliente mañana (p. ej. Codex en `~/.codex/config.toml`) solo se declara en `.chezmoidata/mcp-servers.json` (y su dialecto en `scripts/sync-agent-mcps.py` si usa formato distinto). Valida TODOS los archivos destino antes de escribir (transaccional), preserva el resto de claves/servidores/permisos, es idempotente (sin reescribir si ya coincide) y fuerza `0600` si inyecta encabezados de autorización desde un archivo local. Excluido en `clavis-upstream`.
  - **Alcance global (`scope: "all"`):** `openboard` (`command: "kaku-board"`, `args: ["mcp"]`, `OPENBOARD_STORE=/z/kaku-board/OpenBoard.sqlite`) en AGY, Grok, Cursor y OpenCode. `OPENBOARD_STORE` se propaga en la sesión (`dot_config/environment.d/90-kaku-board.conf` en `clavis`), a nivel de sistema en `/etc/environment.d/90-kaku-board.conf` (`run_onchange_after_kaku-board-store.sh.tmpl`), y en bash, fish y zsh. El hook `run_after_kaku-board-data.sh.tmpl` corre en fase `after` (después de que `run_onchange_before_01-install-packages.sh.tmpl` instala `openboard`, `kaku-board`, `ravn-git-bare-clone`, `sqlite` y `acl`, y después de `install-repos-sync.sh`) y garantiza que `/z/kaku-board/OpenBoard.sqlite` exista desde el arranque: es idempotente (si el archivo ya existe y no está vacío no lo sobrescribe ni choca con procesos abiertos), localiza `/z-home-repos/repos/kaku-board-data/main` (fallback `/z/kaku-board-sync`), lo clona con `ravn-wt clone robert-flo/kaku-board-data` si todavía no existe y ejecuta `make -C <repo> instalar` (excluido en `clavis-upstream`, `guest` y `sandbox`).
  - **Respaldo horario del tablero (`dot_local/bin/executable_rf-kaku-board-sync` + `run_onchange_after_install-kaku-board-sync.sh.tmpl`):** instala `~/.local/bin/rf-kaku-board-sync` (excluido en `clavis-upstream`, `guest` y `sandbox`) y, solo para el usuario dueño `niri` (con `linger` activo vía `loginctl`), crea y habilita `rf-kaku-board-sync.service` + `rf-kaku-board-sync.timer` (`OnCalendar=hourly`, `Persistent=true`, `RandomizedDelaySec=5min`, también en modo headless vía symlink en `timers.target.wants`). El comando trabaja sobre `/z/kaku-board-sync` y solo sube (`make subir`) tras validar lock exclusivo, clon limpio e integridad SQLite, sin prompts ni bajadas automáticas. Si `origin` solo va adelante y el clon no tiene commits propios, se auto-repara con fast-forward; si HEAD está suelto sin commits propios, reengancha a `main`. Frena solo ante conflicto real (divergencia), clon sucio, rebase a medias o base corrupta. Para desactivarlo: `systemctl --user disable --now rf-kaku-board-sync.timer` (y `loginctl disable-linger niri` si también se quiere desactivar linger).
  - **Solo grupo `personal-agents` (`niri` y `niri-classic`):** `tinyfish` (`https://agent.tinyfish.ai/mcp`), `ticktick` (`https://mcp.ticktick.com`) y `honcho` (`https://mcp.honcho.dev`, `X-Honcho-Workspace-ID: UNICA`, clave local `~/.config/honcho/api-key` nunca versionada) en AGY y Grok; **`cloudflare`** (`https://mcp.cloudflare.com/mcp`, Streamable HTTP remoto, OAuth manual con permisos acotados) en **Cursor y OpenCode**, mientras en **AGY** se instala el plugin oficial `cloudflare@antigravity-plugins-partners` (que aporta el MCP `cloudflare` sin duplicarlo en `mcp_config.json`, más 24 skills y reglas de Workers) y sus skills se enlazan en `~/.agents/skills/` para Cursor/OpenCode/Codex sin chocar con `skills-sync`. Además instala el plugin `tinyfish` de Grok (`xai-org/plugin-marketplace`), las CLIs globales `@ticktick/ticktick-cli` y `cf` en `~/.npm-global`, añade la regla oficial de `cf` CLI en `~/.gemini/AGENTS.md` y `~/.config/opencode/AGENTS.md` (idempotente), y garantiza `~/.config/honcho` y `~/.config/cloudflare` en `0700` con sus archivos locales en `0600`.
  - **Cloudflare sin fugas en git (`dot_local/bin/executable_rf-cloudflare-check` + `dot_config/systemd/user-environment-generators/executable_95-cloudflare-env`):** ni el Account ID ni el correo ni tokens se versionan en el repo. En cada PC nueva se guardan localmente en `~/.config/cloudflare/account-id` (`rf-cloudflare-check --set-account <ID>`) y opcionalmente `~/.config/cloudflare/api-token` (ambos `0600`), cargados por bash/fish/zsh; el generador systemd exporta solo `CLOUDFLARE_ACCOUNT_ID` a toda la sesión gráfica (`Niri`, agentes, `make`) sin exponer `CLOUDFLARE_API_TOKEN`. `rf-cloudflare-check` verifica prerrequisitos (`node`, `npm`, `glibc >= 2.35`, `wrangler`, `cf`), permisos locales, plugin/MCP/skills en AGY/Cursor/OpenCode y autenticación Wrangler en subshell no interactiva (`sh -c 'wrangler whoami'`, igual que los agentes y `make deploy`). `--login` ejecuta `wrangler login` y recuerda los pasos de OAuth de MCP/cf.
  - Pruebas: `scripts/tests/test-kaku-board-mcp.sh`, `scripts/tests/test-kaku-board-store.sh`, `scripts/tests/test-kaku-board-data.sh`, `scripts/tests/test-kaku-board-sync.sh`, `scripts/tests/test-niri-agent-mcps.sh` y `scripts/tests/test-cloudflare-setup.sh`.
- `run_after_configure-zaly.sh.tmpl` + `run_onchange_after_install-zaly.sh.tmpl` + `scripts/zaly-settings.json`: zaly (`@zaly/cli`) se instala/actualiza con `pnpm` global si existe (si no, `npm` con el prefix de `~/.npmrc`) y la versión fijada en `ZALY_VERSION` dispara la reinstalación por `run_onchange`. El hook de cada apply mezcla el fragmento `scripts/zaly-settings.json` (`permissions.preset: yolo`, `tools: ["*"]`, UI transparente sin trace de razonamiento y footer completo) en `~/.config/zaly/config.json` sin pisar `resources` (aprobaciones que guarda zaly) ni `mcp` (lo escribe el catálogo unificado de MCPs). Idempotente, y se omite en `guest`/`sandbox`. Prueba: `scripts/tests/test-configure-zaly.sh`.
- `run_after_seed-vscode-config.sh.tmpl`: siembra la config de VS Code desde el clon local de `cursor-config` (`/z-home-repos/repos/cursor-config/main`, `git pull --ff-only` o `ravn-wt clone` si falta) corriendo su `install_vscode_config.sh` con la URL del repositorio. Solo actúa en el apply de `niri` (`id -un` al inicio: `guest`, `sandbox` y cualquier otro usuario salen con 0 antes de getent, git, /tmp y sudo): siembra a los usuarios del grupo `personal-agents` de `.chezmoidata/mcp-servers.json` (hoy `niri` directo y `niri-classic` con `sudo -u niri-classic -H`), leído en ejecución para no enumerar usuarios en el template, con el home de cada uno por `getent passwd`, nunca rutas fijas. Corre en cada apply (`run_after`) y es idempotente por usuario: el marcador `~/.local/state/rf-dotfiles/seed-vscode.done` evita re-sembrar, no siembra si `settings.json` y `keybindings.json` ya tienen contenido (un `{}` o `[]` cuentan como vacíos) ni con VS Code corriendo, limpia `/tmp/vscode_config_setup` antes de cada corrida (compartido entre usuarios) y escribe el marcador solo si el instalador termina en 0, VS Code no arrancó durante el sembrado y no crecieron las extensiones fallidas (`extensiones_fallidas.log`); si algo falla, el próximo apply lo reintenta. Sin sudo avisa y sale 0, salvo `RF_APPLY_FULL=1`, que falla. `cursor-config` sigue siendo la fuente de la configuración: rf-dotfiles no copia sus archivos. Prueba: `scripts/tests/test-seed-vscode-config.sh`.
- `dot_config/btop/`, `dot_config/fastfetch/`: Diagnóstico y visualización CLI.
- `dot_config/mpv/`: Reproductor multimedia con interfaz `uosc` Cupertino, botones MacTahoe y aceleración GPU.
- `dot_config/{chrome,chrome-beta,brave-origin,microsoft-edge-stable}-flags.conf` y `dot_config/chromium-flags.conf.tmpl`: flags de la familia Chromium (Intel HD 530). **Una sola base** (la de `chrome-flags.conf`), idéntica en los cinco; `scripts/tests/test-browser-flag-files.sh` lo exige. Única diferencia: `chromium-flags.conf.tmpl` añade `--load-extension` con las extensiones de Omarchy solo en el perfil `omarchy` y solo si las rutas existen (con una ruta ausente Chromium 155 se queda en el diálogo «Error Loading Extension» y no abre ventana). `--process-per-site` se rechazó: ahorra solo ~15 MiB (PSS 512→497 en Chrome, 637→621 en Edge; mediana de 3) y la caída de una pestaña tumba todas las del mismo sitio (sobreviven 0/2 frente a 2/2, las 3 veces). `--ozone-platform-hint`, `CanvasOopRasterization` y `WaylandWindowDecorations` no existen en ningún binario instalado y se quitaron. Verificación: `make browser-flags-check-all`; evidencia: `scripts/browser-flags-bench` (`run` y `process-model`).
- `dot_config/obsidian/obsidian.json.tmpl`: Registro y apertura automática de la bóveda de notas (`Documents/Notas`).
- `dot_config/spicetify/`: Configuración declarativa de Spicetify (`Themes/Sleek` con esquema `Catppuccin`, extensión `adblock.js` y `modify_config-xpui.ini.tmpl` preservando `[Backup]`), aplicada vía `run_onchange_after_install-spicetify.sh.tmpl`.
- `dot_config/spotify-flags.conf`: Flags nativos de Wayland (`--ozone-platform=wayland`) leídos automáticamente por el wrapper `/usr/bin/spotify` en Arch. **Solo Spotify lleva archivo de flags** (CEF ignora `ELECTRON_OZONE_PLATFORM_HINT`: sin `--ozone-platform=wayland` corre en XWayland; `spicetify` lo repite en `spotify_launch_flags`). VS Code, Antigravity IDE y el Electron del sistema (wrappers `/usr/bin/{code,antigravity-ide,electron}`, que leerían `~/.config/<app>-flags.conf`) no necesitan archivo: ya son Wayland nativo con la variable de sesión (`dot_config/environment.d/30-wayland-toolkits.conf`) y también sin ella. Rechazados con evidencia (`make electron-bench`, `scripts/electron-flags-bench`; `scripts/tests/test-electron-flags-bench.sh` los mantiene fuera): `--enable-wayland-ime`, `--no-sandbox`, `--disable-gpu`, `--disable-gpu-sandbox`, `--ozone-platform=wayland` y `--ozone-platform-hint=auto` en los Electron. La tabla con números y su razón está en el PR de robert-flo/HR-CLAVIS#199.
- `Documents/Notas/`: Bóveda de notas con tema Violet nativo y snippets de difuminado Glass.
- `dot_config/thunderbird/`: Perfil de correo con tema translúcido LiquidBird.
- `dot_bashrc.tmpl`: Entorno interactivo común (incluye exports de Android) + bloque condicional `{{ if eq .chezmoi.username "rollo" }}` para herramientas de administración (DiscoSeguro y Bóveda LUKS).
- `dot_Android/symlink_Sdk`: Enlace simbólico declarativo hacia `/opt/android-sdk`.
- `symlink_Cloud`: Enlace declarativo hacia `/z-drive/cloud`.
- `symlink_Vaughan`: Enlace declarativo hacia `/z-drive/vaughan`.
- `symlink_Idalia`: Enlace declarativo hacia `/z-drive/idalia`.
- `symlink_Uploads-Gracie`: Enlace declarativo hacia `/z-drive/uploads-gracie`.
- `symlink__boveda`: Enlace declarativo hacia `/z-drive/boveda`.
- `dot_Work/symlink_tries`: Enlace declarativo hacia `/z-drive/tries`.
- `dot_config/rclone/symlink_rclone.conf`: Enlace declarativo hacia `/etc/rclone/rclone.conf`.
- `run_before_00-ipv4-prefer.sh`: fija `precedence ::ffff:0:0/96  100` en `/etc/gai.conf` (idempotente; solo activa esa línea, conserva el resto del archivo). En redes sin IPv6 el DNS igual devuelve AAAA y curl/pacman intentan IPv6 primero, lo que da `Resolving timed out after 10000 milliseconds` al sincronizar bases (`pkgs.omarchy.org`, `robert-flo.github.io`). Corre en cada apply antes de los scripts que usan pacman; sin sudo avisa y sale con 0 salvo `RF_APPLY_FULL=1`. Prueba: `scripts/tests/test-ipv4-prefer.sh`.
- `dot_config/rf-omaview/config.json`: configuración del fork `rf-omaview` (visor de imágenes y medios en `[omarchy-personal]`, fuente en `robert-flo/rf-omaview`). `moveDirectory` fija la carpeta a la que `M` mueve la imagen mostrada (default del código `/z/wallpaper-collection`) y `favoriteDirectory` la de `Shift+M` (default `/z/wallpaper-collection/favorites`); `W` fija la imagen actual como wallpaper de Clavis por IPC (`qs -c clavis ipc call wallpaper set`). Se aplica en los perfiles clavis/omarchy/nyxuri y se excluye en `clavis-upstream`.
- `run_after_00-xdg-trash.sh`: garantiza `/.Trash-<uid>` (con `files/` e `info/` en `0700`, dueño del usuario) para que Qt/GLib puedan enviar a la papelera archivos fuera del home (`/z`, `/zt`, `/z-drive`, `/z-home-repos`). La papelera XDG se resuelve por punto de montaje, no por directorio: una sola en `/` cubre todo el montaje raíz, y sin ella omaview/imv/Dolphin fallan con «Could not move … to the Trash». Es idempotente, repara permisos y corre en cada apply; sin sudo avisa y sale con 0 salvo `RF_APPLY_FULL=1`. Prueba: `scripts/tests/test-xdg-trash.sh`.
- Suite global `yt-*` en `/usr/local/bin/` (`scripts/yt-audio`, `scripts/yt-audio-playlist`, `scripts/yt-video`, `scripts/yt-video-playlist`, `scripts/yt-x`): Utilidades globales del sistema para descarga de audio Opus, video 1080p MP4 (horizontal/vertical con subtítulos EN opcionales) y videos de X/Twitter con cookies de Chrome, organizadas bajo `/zt/yt-downloads/{audio,audio-playlist,video,video-playlist,x}` (fallback `~/yt-downloads/`) y dejando `/usr/bin/yt-dlp` 100% nativo; gestionadas vía `run_onchange_after_02-install-system-tools.sh.tmpl`.

### 1.1 Perfil `clavis-upstream` (`niri-upstream`, `niri-haku`, `hypr-upstream`)
Referencia vanilla del upstream: solo `~/.bashrc`, `~/.npmrc`, `~/.config/clavis`, `~/.config/environment.d` y el compositor. `niri-upstream` usa `.upstream/niri/`; `niri-haku` reescribe el prefijo a `/opt/clavis-haku`.
- `hypr-upstream` es la variante Hyprland: recibe `.upstream/hypr/hyprland.lua` (vía `dot_config/hypr/hyprland.lua.tmpl`, que en el resto de usuarios sigue emitiendo la config de Omarchy), sin `~/.config/niri` ni los drop-ins de `clavis-shell.service`, y con `10-clavis-upstream.conf` apuntando a `/opt/clavis-hyprland`. Ese prefijo lo compila la estación desde `StatIndet/quickshell` rama `codex/hyprland` (`/usr/local/bin/update-niri-desktop.sh` §3.3) y la sesión la levanta `clavis-hyprland.target` + `clavis-hyprland-shell.service`.
- Atajos de la sesión Hyprland: `SUPER+Return` kitty, `SUPER+D` fuzzel, `SUPER+Space` lanzador de Clavis por IPC, `SUPER+Q/F/V`, `SUPER+flechas` y `SUPER+1..9`. El lanzador de la shell se carga con el hook `scripts/hypr/session.lua` del propio prefijo.

### 2. Perfil Clavis (`niri*`, salvo `niri-upstream`)
Archivos de la experiencia Wayland Clavis Shell (Quickshell) y Niri:
- `dot_config/niri/`: `config.kdl`, atajos de teclado, reglas de ventana, acciones y esquinas.
- `.personal/niri/config.kdl` + `dot_config/niri/config.kdl.tmpl`: al iniciar sesión se lanzan la app GUI de Pine (`spawn-at-startup "gtk-launch" "pine-desktop"`) y X Bookmarks (`spawn-at-startup "gtk-launch" "X Bookmarks"`). Ambos abren en el escritorio 2 con `workspace "1"`, `workspace "2"` y dos reglas `window-rule` con `match at-startup=true` y `open-on-workspace "2"`. Los app-id Wayland reales son `pine-desktop` y `chrome-robert-flo.github.io__x-bookmarks_-Default` (no `Pine`, que es el `StartupWMClass` del `.desktop`). Aplica a `niri`, `niri-classic` y `niri-test`; `niri-upstream` y `niri-haku` usan `.upstream/niri/config.kdl` y no lo reciben. `gtk-launch` viene de `gtk3` (`.chezmoidata/packages.json`). Prueba: `scripts/tests/test-niri-startup-apps.sh`.
- `dot_config/clavis/config.json.tmpl`: Configuración central de Clavis Shell (con `{{ .chezmoi.homeDir }}`). Si `make diff` lo marca, la sección de drift de abajo dice qué mecanismo usar.
- `dot_config/gtk-3.0/`, `dot_config/gtk-4.0/`: Temas visuales MacTahoe Dark GTK.
- `dot_config/fcitx5/`: Tema visual Matugen para métodos de entrada.
- `dot_config/environment.d/clavis-mpvpaper.conf.tmpl`: Variables de sesión Wayland.
- `dot_config/environment.d/40-xdg-menu.conf` + `run_onchange_after_03-rebuild-ksycoca.sh.tmpl`: **Dolphin conviviendo con Nautilus** (Nautilus sigue siendo el gestor de `inode/directory`; Dolphin se usa a mano). Sus paquetes (`dolphin`, `kde-cli-tools`, `ffmpegthumbs`, `kdegraphics-thumbnailers`, `breeze-icons`, `archlinux-xdg-menu`) viven solo en `.chezmoidata/packages.json`. El submenú «Abrir con» de Dolphin ya lista aplicaciones por tipo MIME sin nada extra; lo que fuera de Plasma sale vacío es el diálogo «Otra aplicación…» (árbol de aplicaciones), porque falta el menú de aplicaciones: `archlinux-xdg-menu` instala `/etc/xdg/menus/arch-applications.menu` y `XDG_MENU_PREFIX=arch-` (solo perfil `clavis`; `systemd --user` lo lee de `environment.d` y entra en la sesión al volver a iniciarla) hace que KDE lo use. Un caché `ksycoca` creado antes de eso no lo incluye (Dolphin no lo regenera solo), así que el script (inerte fuera de `clavis`) lo reconstruye con el prefijo; bajo `sudo -u niri-test` heredando el entorno de otro usuario `kbuildsycoca6` devuelve 255 («changing ownership of database»; con `env -i` y en una sesión real sale con 0) y el script lo avisa con el código y el error, sin fallar. `ffmpegthumbs` (miniaturas de video de KIO) no sustituye a `ffmpegthumbnailer` (otras apps) y `breeze-icons` se declara aunque `ark` lo traiga, para que no desaparezca como dependencia huérfana. No se toca `QT_QPA_PLATFORMTHEME=gtk3` (`qt-gtk3.conf`). Los programas de terminal lanzados desde Dolphin (p. ej. Helix) fallan con «Terminal konsole not found» hasta fijar `TerminalApplication` en `kdeglobals`; queda fuera de este alcance. Prueba: `scripts/tests/test-dolphin-integration.sh`.
- `dot_config/create_dolphinrc`: preferencias de Dolphin **sembradas una sola vez** (`create_` de chezmoi: se crea si no existe y nunca se sobrescribe, porque Dolphin reescribe su propio `dolphinrc`; si Dolphin ya corrió antes en ese perfil, no se siembra). Solo lo portable: `[MainWindow] MenuBar=Disabled` (en 26.08 el menú ya nace oculto; se fija para que no dependa del valor por defecto), `[General] ShowStatusBar=Disabled`, iconos de 16 px (`[PlacesPanel]` y la barra de herramientas) y `[PreviewSettings] Plugins` (la lista del origen más `gsthumbnail` para PDF, que aporta `kdegraphics-thumbnailers`). Origen: el `dolphinrc` del usuario `hyde` (Rollo); se descartó `2560x1080 screen: Window-Maximized` (pantalla de ese equipo) y cualquier clave de colores de HyDE. **`ShowStatusBar=false` del origen es obsoleto**: desde que `ShowStatusBar` es un enum (`Small|FullWidth|Disabled`) un `false` se ignora y la barra sigue visible; verificado con Dolphin 26.08. Solo perfil `clavis` (`.chezmoiignore.tmpl`). Tema: Dolphin hereda el GTK `MacTahoe-Dark` por `QT_QPA_PLATFORMTHEME=gtk3`; en la captura de la ventana principal y del diálogo «Otra aplicación…» (tema oscuro, selección, botones) no se vio nada roto, así que no se abre ticket de Kvantum (sigue instalado, sin cablear); el veredicto cubre solo esas vistas. Prueba: `scripts/tests/test-dolphin-integration.sh` (incluye el doble `chezmoi apply` en un destino temporal).
- `dot_config/systemd/user/niri.service.wants/`: Enlaces declarativos a `clavis-shell.service` y `clavis-clipboard.service`.
- `dot_config/waybar/`, `dot_config/mako/`, `dot_config/fuzzel/`: Barras y notificaciones auxiliares. En el perfil clavis el servidor de notificaciones es el de Clavis Shell (`qs`). `mako`, `swaync` y `dunst` publican los tres `org.freedesktop.Notifications`; dbus-broker se queda con el primero (`fr.emersion.mako.service`) e ignora los otros como duplicados. Cualquier `notify-send` anterior a que Quickshell termine de cargar arranca `mako.service` por activación D-Bus y Clavis registra «already registered». Por eso `dot_config/systemd/user/symlink_{mako,swaync,dunst}.service` apuntan a `/dev/null` (máscara de usuario, solo clavis: `.config/systemd/**` no se aplica en omarchy). `run_onchange_after_mask-notification-daemons.sh.tmpl` hace `daemon-reload` y los para; al soltar el nombre, `qs` lo vuelve a tomar sin reiniciar la shell. `swaync` y `dunst` no están en `packages.json` (en esta máquina se instalaron el 22 Nov 2026); la máscara cubre el caso igual. Prueba: `scripts/tests/test-notification-daemon-mask.sh`.
- `dot_local/bin/`: Scripts de postinstalación y optimización (`executable_niri-dotfiles-postinstall`).
- `dot_local/bin/executable_zen-single-window` + `dot_local/share/applications/zen.desktop`: Zen en **ventana única**. El script enfoca la ventana existente o recorta el `sessionstore` a una sola ventana antes de lanzar `zen-browser`; los enlaces y archivos pasan tal cual a Zen. `clavis-browser.sh` lo usa, así que `Mod+Alt+2` y `Mod+B` comparten comportamiento, y el `.desktop` del menú también apunta al wrapper. Atajos Niri personales en `.personal/niri/config.kdl`: `Mod+Alt+0` abre el selector de wallpapers de Clavis, `Mod+Alt+flechas` redimensiona ancho de columna / alto de ventana, y solo se agregan acciones que Clavis aún no ata: `Mod+Alt+S` ventana sticky, `Mod+Alt+V` historial del portapapeles en fuzzel, `Mod+Alt+Z` television en scratchpad y `Mod+Alt+G` expandir. Lo ya existente en `dot_config/niri/clavis/binds.kdl` no se duplica: `Mod+Alt+B` transparencia, `Super+F9` animaciones, `Super+F11` barras y `Super+F12` maximizar todo.
- `dot_local/share/applications/deepseek-harness.desktop`: lanzador de **DeepSeek Harness Desktop** (`Name=DeepSeek Harness`, `Exec` con `DSH_DESKTOP_GLASS=1` hacia `/opt/deepseek-harness-desktop/deepseek-harness`, `Icon=deepseek-harness`, `StartupWMClass=deepseek-harness`, handler `x-scheme-handler/dsh`). Solo perfil `clavis` (`.local/share/applications/**` está en `.chezmoiignore.tmpl` para el resto). Prueba: `scripts/tests/test-deepseek-harness-zcode.sh`.
- **Torrential bilingüe (`run_onchange_after_install-torrential.sh.tmpl` + `dot_config/torrential/modify_config.yaml.tmpl` + `dot_local/bin/executable_rf-torrential-webapp`)**: solo perfil `clavis` (`niri*`, excluido en `clavis-upstream`, `guest` y `sandbox`). El hook instala el binario oficial de `nexxeln/torrential` en `~/.local/bin/torrential` (con verificación `.sha256`, dejando luego que `updates: auto` lo actualice), habilita `torrential.service` (también en modo headless) e instala la skill (`torrential skill install`, que convive sin conflicto con `skills-sync`). `modify_config.yaml.tmpl` converge `updates: auto`, `player: mpv` y `subtitles.online: true` preservando `preferences.language` (alternado en caliente por los lanzadores sin reiniciar el motor ni generar drift) y `sources.torznab`. `rf-torrential-webapp [auto|es] [args...]` fija `--language auto` o `--language spanish`, resuelve la URL real vía `torrential web --no-open --json` (puerto fijo `47919` con fallback automático y auto-arranque del motor) y abre `http://localhost:<puerto>/` con `ravn-launch-webapp` usando perfiles aislados en `~/.local/state/rf-torrential-webapp/{en,es}` (`TorrentialEN` / `TorrentialES`) para emitir `StartupWMClass` únicos en Wayland (`chrome-localhost__-TorrentialEN` y `chrome-localhost__-TorrentialES`) que coinciden con los dos `.desktop` de `ravn-webapps` (`Torrential` y `Torrential ES`). `dot_config/mpv/mpv.conf` define `alang=es,spa,en,eng` y `slang=es,spa,en,eng` para `torrential play`. Prueba: `scripts/tests/test-torrential.sh`.
- `dot_local/share/`: Perfiles Matugen, paletas de colores y fuentes.
- `dot_local/bin/executable_chrome-h264` + `dot_local/share/chrome-h264/h264only.js`: **opt-in** para H.264 en YouTube con Chrome estable, Beta, Chromium y Edge (`chrome-h264 -b stable|beta|chromium|edge`; un perfil dedicado por navegador; Brave Origin 158 no sirve: su binario rechaza `--remote-debugging-pipe`) (la HD 530 decodifica H.264 por VA-API, no VP9/AV1). Activar: `chrome-h264 [URL]`; desactivar: abrir Chrome normal; limpiar: `chrome-h264 --clean`. Perfiles dedicados en `~/.local/state/chrome-h264/<navegador>`; el perfil normal no se toca. Mecanismos probados:
  - `--load-extension`: **descartado**. Chrome de marca 158 (estable y Beta) lo ignora; Chromium 155 sí lo carga.
  - Depuración remota sobre el perfil por defecto: bloqueada por Chrome de marca; por eso el perfil dedicado.
  - Inyección CDP por `--remote-debugging-pipe` (sin puerto TCP) con `Page.addScriptToEvaluateOnNewDocument`: **elegido**; sin extensión ni cambios en `/`.
  - Medido con `scripts/browser-flags-bench -u <YouTube> [-i h264only.js]` (1080p60, tres ventanas, mediana): VP9 por software (`VpxVideoDecoder`) 106–127 % de un núcleo y 40–53 % de CPU del sistema; AV1 por software (Dav1d) 98–126 % y 62–68 %; con H.264 (`VaapiVideoDecoder`) 39–53 % y 49–52 %. Los frames perdidos dependen de la carga puntual de la máquina (0 a ~300 en los tres casos), no del códec.

### Drift entre `$HOME` y la fuente

`make diff` compara el `$HOME` con la copia de producción (`chezmoi source-path`; aquí `/z/rf-dotfiles`). `make apply-clavis` aplica el directorio desde el que se corre. Un cambio sin commit no está en `origin`: `make pull` no lo publica. Hecho cuando `chezmoi diff -S /z/rf-dotfiles -- <ruta del $HOME>` sale vacío.

Tres mecanismos. El criterio es quién escribe el archivo después del apply.

1. **Chezmoi es el dueño del archivo entero.** Caso: `dot_config/niri/statindet-colors.kdl`. Se copia tal cual. El anillo de foco que ya corría en el home (`active-color "#4b5c92"`, gradiente hacia `"#745470"`) reemplazó al de la fuente (`"#156683"` hacia `"#5e5a7d"`). Copiar el archivo del home sobre la fuente. `statindet-animations.kdl` y `statindet-windowrule.kdl` ya coincidían y no se tocaron.

2. **La app reescribe el archivo y chezmoi solo fija unas claves, aunque el archivo ya exista.** Caso: `~/.config/clavis/ui-preferences.json`, vía `dot_config/clavis/modify_ui-preferences.json`. La fuente solo aporta cuatro rutas en `/zt`: `recordingVideoDirectory`, `recordingGifDirectory`, `recordingMicrophoneDirectory`, `recordingSystemAudioDirectory`. El resto (reloj, clima, grilla, tarjetas, nube) lo guarda Clavis. Un template normal en el apply sustituye el archivo por esas cuatro claves. `create_` (el de `create_dolphinrc`) siembra una vez y no vuelve a escribir: sirve cuando la app no crea el archivo antes. Clavis lo crea primero, sin las rutas, así que el mecanismo es `modify_`: lee el JSON por stdin, pone esas cuatro claves en `/zt` y, si ya valen `/zt`, devuelve la entrada sin cambiar un byte. Así el diff queda vacío con el estado vivo intacto. El `modify_` de Spicetify es otro caso: reescribe su config y solo conserva `[Patch]` y `[Backup]`.

3. **El template es la config y el home trae la clave que la app ya migró.** Caso: `dot_config/clavis/config.json.tmpl`, `keystone.dimensions`. El home tenía `"clockPadding": 20`; el template tenía `"compactLength": 220`. Se dejó `clockPadding`. El home no termina en salto de línea; el template cierra con `{{- end -}}` para que el render tampoco.

### 3. Perfil Omarchy (`rollo`, `omarchy-test`, `omarchy`)
Archivos de la experiencia Hyprland bajo Omarchy Quattro (4.6):
- `dot_config/omarchy/shell.json`: Barra de estado superior, reloj mundial (`elsewhen`), dock inferior con aplicaciones ancladas (`dock.pinned`) y control de energía.
- `dot_local/state/omarchy/workspace-layouts/1.lua`: Layout `o.workspace_mode({ workspace = "1", mode = "floating" })`. **Obligatorio para que Omarchy 4.6 muestre el dock en el primer workspace**.

### 4. Perfil Nyxuri (`nyxuri`, `nyxuri-test`, `nyxuri-legacy`)
- Recibe exclusivamente las **Herramientas Comunes** (lazygit, fish, alacritty, bashrc).
- Su motor de escritorio se gestiona de forma autónoma mediante la CLI `nyxuri` vinculada a `/z/nyxuri`.

---

## 🛡️ Gobernanza de `.chezmoiignore.tmpl`

Toda nueva ruta agregada que no pertenezca a la categoría **Común** debe estar registrada en `.chezmoiignore.tmpl` dentro de su respectivo bloque de exclusión:

```text
# Excluir dotfiles de Clavis para otros perfiles
{{ if ne $profile "clavis" }}
.config/niri/**
.config/clavis/**
.config/gtk-3.0/**
.config/gtk-4.0/**
.config/fcitx5/**
.config/mpv/**
.config/obsidian/**
.config/environment.d/**
.config/waybar/**
.config/mako/**
.config/fuzzel/**
.config/thunderbird/**
.icons/**
.local/bin/**
.local/share/**
Documents/**
clavis-postinstall.sh
{{ end }}

# Excluir dotfiles de Omarchy para otros perfiles
{{ if ne $profile "omarchy" }}
.config/hypr/**
.config/omarchy/**
.local/state/omarchy/**
{{ end }}
```

---

## 📦 Manifiesto de Paquetes (`.chezmoidata/packages.json`)

El archivo `.chezmoidata/packages.json` estructura los paquetes en 3 arrays JSON:
1. `"official"`: Paquetes del repositorio oficial de Arch Linux (`pacman`).
2. `"personal"`: Paquetes empaquetados por `pj-omarchy` y servidos por `omarchy-personal-repo` (`herdr`, suite `ravn-*`).
3. `"aur"`: Paquetes de Arch User Repository (`yay`).

### Ciclo de Sincronización Automática
El script de plantilla `run_onchange_before_01-install-packages.sh.tmpl` contiene la directiva:
```text
# packages.json hash: {{ include ".chezmoidata/packages.json" | sha256sum }}
```
Al modificar `.chezmoidata/packages.json`, Chezmoi detecta el cambio de hash en la siguiente ejecución de `chezmoi apply` e invoca automáticamente la reconciliación de paquetes faltantes. Ese script instala lo que falta y, solo cuando vuelve a correr, sube `herdr` si `pacman -Qu` lo lista.

`run_before_01-upgrade-ravn-webapps.sh.tmpl` corre en cada apply (con sudo) y hace `pacman -Sy --needed ravn-webapps`. Los `.desktop` de las webapps viven en ese paquete (`/usr/share/applications`), el mismo para todos los usuarios; la clase de ventana que el dock de Clavis usa para el icono va ahí, no en una copia de `~/.local/share/applications`. Sin este script, un release nuevo no entra hasta que cambia `packages.json`. Prueba: `scripts/tests/test-ravn-webapps-upgrade.sh`.

`run_before_02-splayer-desktop.sh.tmpl` corre en cada apply. `splayer-next-bin` instala `/usr/share/icons/hicolor/512x512/apps/SPlayer-Next.png` y el `.desktop` pide `Icon=splayer-next`; el tema distingue mayúsculas y el dock y Spotlight muestran el icono genérico. `Exec` apunta a `/usr/local/bin/splayer-next`, que el paquete no crea (el binario es `/usr/bin/splayer-next`). El script deja en `~/.local/share/applications/top.imsyy.splayer_next.desktop` la misma ficha con `Icon=SPlayer-Next` y el `Exec` del paquete, y la borra si el paquete ya viene corregido o si no está instalado. No toca un `.desktop` del usuario sin la marca `# rf-dotfiles`. Prueba: `scripts/tests/test-splayer-desktop.sh`.

`run_before_03-hicolor-icons.sh.tmpl` corre en cada apply, después de instalar paquetes. Si un `.desktop` pide un `Icon=` que el tema activo no resuelve y existe una fuente (por ejemplo solo `hicolor/1024x1024`, tamaño que `index.theme` no lista), rasteriza PNG de 256 y 48 en `~/.local/share/icons/hicolor/{256x256,48x48}/apps/`, el mismo par que publica `ravn-webapps`. Las copias quedan anotadas en `~/.local/state/rf-dotfiles/hicolor-icons.list` y se borran cuando el tema ya resuelve el nombre sin ellas o cuando el lanzador desaparece. No pisa un PNG de usuario que el hook no escribió. Si cambió algún icono y `clavis-shell.service` está activo, reinicia Clavis porque cachea iconos al arrancar. Prueba: `scripts/tests/test-hicolor-icons.sh`.

---

## 🖥️ Display Manager (SDDM canónico, greetd enmascarado)

- **Política:** SDDM es el único display manager activo de la estación. `greetd` (y con él Noctalia Greeter, el plugin `greeter` de nyxuri) permanece instalado pero **enmascarado**: un `systemctl enable greetd` falla en vez de arrebatarle el arranque a SDDM.
- **Hook:** `run_onchange_after_70-display-manager-sddm.sh.tmpl` converge el sistema en cada apply (idempotente): enmascara `greetd`, deshabilita competidores habilitados (`gdm`, `lightdm`, `ly`) y fuerza `sddm` como `display-manager.service`. Sin sudo avisa y sale; con `RF_APPLY_FULL=1` falla para no dar un apply "exitoso" falso.
- **Doctor:** `make doctor` reporta `sddm` habilitado y `greetd` enmascarado; marca error si hay deriva.
- **Paquete:** `sddm` se declara en `.chezmoidata/packages.json` (official) para que nunca falte.
- **Cambio intencional a greetd:** `sudo systemctl unmask greetd && sudo systemctl enable --force greetd && sudo systemctl disable sddm`, y volver a enmascararlo al terminar. La nota `01.4` del vault de workstation documenta el procedimiento.
- **Prueba:** `scripts/tests/test-display-manager-sddm.sh` (fake `systemctl`/`pacman`/`sudo`: convergencia, idempotencia, sin sddm, sin sudo y fallo en apply completo sin sudo).

---

## Apagado nocturno (23:45–05:00)

- **Política:** la estación se apaga a las 23:45 y no permanece usable hasta las 05:00. El encendido de la mañana lo hace la persona; no hay `rtcwake`.
- **Avisos:** a las 23:30 y 23:40, `notify-send` persistente (`-u critical -t 0`) a cada sesión gráfica con UID ≥ 1000.
- **Corte:** `rf-night-shutdown.timer` dispara `enforce` a las 23:45. El servicio de arranque y `rf-night-guard.timer` (cada minuto entre 23:45 y 04:59) vuelven a apagar si alguien enciende la PC dentro de la ventana. `run_after_99-night-shutdown.sh` hace el mismo corte al terminar un apply.
- **Hook:** `run_onchange_after_71-install-night-shutdown.sh.tmpl` instala `/usr/local/bin/rf-night-shutdown` y las unidades en `/etc/systemd/system`. El servicio de boot se habilita sin `--now` para no cortar el apply a mitad. Sin sudo avisa y sale; con `RF_APPLY_FULL=1` falla. Excluido en `clavis-upstream`, `guest` y `sandbox`.
- **Doctor:** `make doctor` avisa si `rf-night-shutdown.timer` no está habilitado.
- **Prueba:** `scripts/tests/test-night-shutdown.sh`.

---

## 🔄 Protocolo de Modificación y Despliegue Seguro

1. **Área de Trabajo y Ubicaciones:**
   - Repositorio de trabajo local: `/home/rollo/Work/tries/rf-dotfiles`
   - Repositorio compartido central: `/z/rf-dotfiles` (permisos `2775`, propietario `rollo:wheel`, `git config core.fileMode false`).
2. **Validación en Testbench:**
   - Probar siempre los cambios en cuentas desechables antes de tocar producción:
     ```bash
     # Para cambios en Clavis:
     sudo -u niri-test -H chezmoi diff --source=/z/rf-dotfiles
     sudo -u niri-test -H chezmoi apply --source=/z/rf-dotfiles --force
     sudo -u niri-test niri validate

     # Para cambios en Omarchy:
     sudo -u omarchy-test -H chezmoi diff --source=/z/rf-dotfiles
     sudo -u omarchy-test -H chezmoi apply --source=/z/rf-dotfiles --force
     ```
3. **Aplicación a Producción:**
   - Una vez validado en el testbench:
     ```bash
     sudo -u niri -H chezmoi apply --source=/z/rf-dotfiles --force
     chezmoi apply --source=/z/rf-dotfiles --force   # Para usuario administrador rollo
     ```
4. **Git:**
   - Rama principal: `master`.
   - Cero trailers de `Co-authored-by` o atribución a IAs.
   - Tras pushear cambios a GitHub (`origin master`), actualizar de inmediato el clon central en `/z/rf-dotfiles`:
     ```bash
     git -C /z/rf-dotfiles pull --ff-only origin master
     ```
   - Ejecutar `make converge` en el vault de workstation para certificar que el playbook reporta `Cambios aplicados en capas 01-07: 0`.

### Shortcut map de Clavis (override manual)

- Fuente versionada: `dot_config/clavis/shortcut-map.json` → `~/.config/clavis/shortcut-map.json`.
- El overlay `ShortcutMap.qml` lo lee en caliente (`FileView` con `watchChanges`); al editarlo no hace falta reiniciar `clavis-shell`.
- Campos:
  - `order`: orden de las secciones.
  - `titles`: renombra secciones.
  - `categories`: `"Tecla": "Categoría"` o `["Categoría A", "Categoría B"]` para que una tecla aparezca en varias secciones.
  - `hidden`: teclas que no se muestran.
  - `extra`: entradas que el parser upstream de Niri no entrega. Los binds de rueda (`WheelScroll`) se filtran en `niri_config.py`, así que viven aquí.
- Flujo al cambiar keybindings:
  1. Actualizar la configuración de Niri.
  2. Ejecutar `clavis-shortcut-map-check` (valida el JSON contra los bindings reales).
  3. Ajustar `shortcut-map.json`.
  4. `chezmoi apply --source=/z/rf-dotfiles` y verificar el overlay con `Mod+Slash`.
- No editar a mano `/etc/xdg/quickshell/clavis/...`: el overlay se actualiza desde el fork de Clavis (`/opt/src/quickshell`) y este JSON solo controla la presentación.

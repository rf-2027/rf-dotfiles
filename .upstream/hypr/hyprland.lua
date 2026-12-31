-- Sesión Hyprland vanilla para Clavis Shell (StatIndet/quickshell, rama
-- codex/hyprland). Sin Omarchy y sin la config personal: solo lo necesario para
-- arrancar la shell y un juego de atajos mínimo.
--
-- XDG_CONFIG_DIRS y QML2_IMPORT_PATH llegan por /usr/local/bin/
-- clavis-hyprland-session y por el Environment= de
-- clavis-hyprland-shell.service, así que el Lua no toca el entorno.

hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })

hl.config({
  general = { gaps_in = 8, gaps_out = 16, border_size = 2 },
  decoration = { rounding = 8 },
  input = {
    kb_layout = "us",
    numlock_by_default = true,
    touchpad = { natural_scroll = true },
  },
})

-- El hook de la rama importa el entorno a systemd y levanta
-- clavis-hyprland.target en hyprland.start.
dofile("/opt/clavis-hyprland/etc/xdg/quickshell/clavis/scripts/hypr/session.lua")

-- ============================================================================
-- Clavis Shell IPC (targets verificados en /opt/clavis-hyprland)
-- ============================================================================
hl.bind("SUPER + SPACE", hl.dsp.exec_cmd("qs -c clavis ipc call spotlight toggle"), { description = "Launcher: Spotlight" })
hl.bind("SUPER + SHIFT + SPACE", hl.dsp.exec_cmd("qs -c clavis ipc call spotlight openMode apps"), { description = "Launcher: Apps" })
hl.bind("SUPER + CTRL + SPACE", hl.dsp.exec_cmd("qs -c clavis ipc call spotlight commands"), { description = "Launcher: Commands" })
hl.bind("SUPER + P", hl.dsp.exec_cmd("qs -c clavis ipc call spotlight openMode clipboard"), { description = "Clavis: Clipboard Manager" })
hl.bind("SUPER + ALT + W", hl.dsp.exec_cmd("qs -c clavis ipc call spotlight openMode wallpapers"), { description = "Launcher: Wallpapers" })
hl.bind("SUPER + ALT + 0", hl.dsp.exec_cmd("qs -c clavis ipc call spotlight openMode wallpapers"), { description = "Wallpaper: Picker" })
hl.bind("SUPER + W", hl.dsp.exec_cmd("qs -c clavis ipc call wallpaper random"), { description = "Wallpaper: Random" })
hl.bind("SUPER + SLASH", hl.dsp.exec_cmd("qs -c clavis ipc call shortcut-map toggle"), { description = "Shortcut Map" })
hl.bind("SUPER + BACKSPACE", hl.dsp.exec_cmd("qs -c clavis ipc call power-menu toggle"), { description = "Power Menu" })
hl.bind("SUPER + SHIFT + BACKSPACE", hl.dsp.exec_cmd("qs -c clavis ipc call lock open"), { description = "Lock Screen" })
hl.bind("SUPER + N", hl.dsp.exec_cmd("qs -c clavis ipc call sidebar toggle dashboard"), { description = "Sidebar: Dashboard" })
hl.bind("SUPER + A", hl.dsp.exec_cmd("qs -c clavis ipc call sidebar toggle quicksettings"), { description = "Sidebar: Quick Settings" })
hl.bind("SUPER + F2", hl.dsp.exec_cmd("qs -c clavis ipc call keystone hub"), { description = "Keystone: Hub" })
hl.bind("SUPER + F3", hl.dsp.exec_cmd("qs -c clavis ipc call keystone lyrics"), { description = "Keystone: Lyrics" })
hl.bind("SUPER + F4", hl.dsp.exec_cmd("qs -c clavis ipc call keystone tools"), { description = "Keystone: Tools" })
hl.bind("SUPER + F5", hl.dsp.exec_cmd("qs -c clavis ipc call sidebar toggle weather"), { description = "Sidebar: Weather" })
hl.bind("SUPER + F6", hl.dsp.exec_cmd("qs -c clavis ipc call control-center toggle account"), { description = "Control Center: Account" })

-- ============================================================================
-- Aplicaciones base
-- ============================================================================
hl.bind("SUPER + RETURN", hl.dsp.exec_cmd("kitty"), { description = "Terminal: kitty" })
hl.bind("SUPER + T", hl.dsp.exec_cmd("ghostty"), { description = "Terminal: ghostty" })
hl.bind("SUPER + D", hl.dsp.exec_cmd("fuzzel"), { description = "Lanzador de aplicaciones" })
hl.bind("SUPER + ALT + 1", hl.dsp.exec_cmd("nautilus"), { description = "Archivos: nautilus" })
hl.bind("SUPER + ALT + 2", hl.dsp.exec_cmd("zen-browser"), { description = "Navegador: Zen" })

-- ============================================================================
-- Ventanas y foco (migrado desde Niri)
-- ============================================================================
hl.bind("SUPER + Q", hl.dsp.window.close(), { description = "Cerrar ventana" })
hl.bind("SUPER + F", hl.dsp.window.fullscreen(), { description = "Pantalla completa" })
hl.bind("SUPER + V", hl.dsp.window.float({ action = "toggle" }), { description = "Flotante" })
hl.bind("SUPER + SHIFT + E", hl.dsp.exit(), { description = "Salir de Hyprland" })

hl.bind("SUPER + H", hl.dsp.focus({ direction = "left" }), { description = "Foco izquierda" })
hl.bind("SUPER + J", hl.dsp.focus({ direction = "down" }), { description = "Foco abajo" })
hl.bind("SUPER + K", hl.dsp.focus({ direction = "up" }), { description = "Foco arriba" })
hl.bind("SUPER + L", hl.dsp.focus({ direction = "right" }), { description = "Foco derecha" })
hl.bind("SUPER + left", hl.dsp.focus({ direction = "left" }))
hl.bind("SUPER + down", hl.dsp.focus({ direction = "down" }))
hl.bind("SUPER + up", hl.dsp.focus({ direction = "up" }))
hl.bind("SUPER + right", hl.dsp.focus({ direction = "right" }))

hl.bind("SUPER + CTRL + H", hl.dsp.window.move({ direction = "left" }), { description = "Mover ventana izquierda" })
hl.bind("SUPER + CTRL + J", hl.dsp.window.move({ direction = "down" }), { description = "Mover ventana abajo" })
hl.bind("SUPER + CTRL + K", hl.dsp.window.move({ direction = "up" }), { description = "Mover ventana arriba" })
hl.bind("SUPER + CTRL + L", hl.dsp.window.move({ direction = "right" }), { description = "Mover ventana derecha" })
hl.bind("SUPER + CTRL + left", hl.dsp.window.move({ direction = "left" }))
hl.bind("SUPER + CTRL + down", hl.dsp.window.move({ direction = "down" }))
hl.bind("SUPER + CTRL + up", hl.dsp.window.move({ direction = "up" }))
hl.bind("SUPER + CTRL + right", hl.dsp.window.move({ direction = "right" }))

-- ============================================================================
-- Workspaces 1..9 (CTRL como Niri + SHIFT como alias de Hyprland)
-- ============================================================================
for workspace = 1, 9 do
  local id = tostring(workspace)
  hl.bind("SUPER + " .. workspace, hl.dsp.focus({ workspace = id }))
  hl.bind("SUPER + CTRL + " .. workspace, hl.dsp.window.move({ workspace = id }))
  hl.bind("SUPER + SHIFT + " .. workspace, hl.dsp.window.move({ workspace = id }))
end

-- ============================================================================
-- Audio, media y brillo
-- ============================================================================
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.1+ -l 1.0"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.1-"), { locked = true, repeating = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"), { locked = true })
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl pause"), { locked = true })
hl.bind("XF86AudioStop", hl.dsp.exec_cmd("playerctl stop"), { locked = true })
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), { locked = true })
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), { locked = true })
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd("brightnessctl --class=backlight set +10%"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl --class=backlight set 10%-"), { locked = true, repeating = true })

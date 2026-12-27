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

hl.bind("SUPER + RETURN", hl.dsp.exec_cmd("kitty"), { description = "Terminal" })
hl.bind("SUPER + D", hl.dsp.exec_cmd("fuzzel"), { description = "Lanzador de aplicaciones" })
hl.bind("SUPER + SPACE", hl.dsp.exec_cmd("qs -c clavis ipc call launcher toggle"), { description = "Lanzador de Clavis" })

hl.bind("SUPER + Q", hl.dsp.window.close(), { description = "Cerrar ventana" })
hl.bind("SUPER + F", hl.dsp.window.fullscreen(), { description = "Pantalla completa" })
hl.bind("SUPER + V", hl.dsp.window.float({ action = "toggle" }), { description = "Flotante" })
hl.bind("SUPER + SHIFT + E", hl.dsp.exit(), { description = "Salir de Hyprland" })

for workspace = 1, 9 do
  local id = tostring(workspace)
  hl.bind("SUPER + " .. workspace, hl.dsp.focus({ workspace = id }))
  hl.bind("SUPER + SHIFT + " .. workspace, hl.dsp.window.move({ workspace = id }))
end

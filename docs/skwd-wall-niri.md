# Spec: skwd-wall v2 en la sesión niri de Clavis

Fecha: 26 de diciembre de 2026

Estado: prueba en la sesión niri que ya corre Clavis. El cambio de reglas de capa está en el árbol de trabajo de `rf-dotfiles` y no está en un commit. `skwd-wall` no está en `.chezmoidata/packages.json`.

## Qué queda hecho

skwd-wall `1.0.0-beta.29` convive con Clavis en esta sesión. Clavis sigue siendo el fondo del escritorio normal y el dueño de los atajos de wallpaper. skwd-wall pinta dentro del backdrop de niri y abre su selector como una capa encima del escritorio.

El checkout de este repo no compila aquí: `Cargo.toml` depende de hermanos que no están (`skwd-deck`, `skwd-lens`, `skwd-paper`). La instalación es la del AUR, el mismo beta:

| Paquete | Versión | Rol |
| --- | --- | --- |
| `skwd-wall-v2-bin` | `1.0.0_beta.29-1` | Selector (`skwd-wall-v2`) y cliente (`skwd-helm`) |
| `skwd-deck-bin` | `1.0.0_beta.29-1` | Dependencia del selector |
| `skwd-paper-bin` | `1.0.0_beta.29-1` | Renderer (`skwd-paper-v2`, `skwd-wall-still`) |

`skwd-lens-bin` no está instalado. Sin él no hay búsqueda semántica. El daemon avisa de que el pack semántico no está y sigue con el resto.

## Daemon

Unidad de usuario `skwd-walld.service`, habilitada y activa solo para este usuario. Arranca con `skwd-walld --wait-for-session` y escucha en `$XDG_RUNTIME_DIR/skwd-wall-v2/wall.sock`.

La biblioteca es `/z/wallpaper-collection`, la misma que ya usa Clavis. El daemon también creó `$HOME/Pictures/Wallpapers` vacío la primera vez, antes de apuntar la config a `/z`.

## Config del selector

Archivo `$HOME/.config/skwd-wall-v2/config.json`. Chezmoi no lo gestiona. Claves que definen la prueba:

```json
{
  "library": { "folders": ["/z/wallpaper-collection"] },
  "paths": { "wallpaper": "/z/wallpaper-collection" },
  "paper": { "wallpaperLayer": "background" },
  "niri": {
    "overviewMode": "separate",
    "overviewBackdrop": true,
    "backdropFollowWallpaper": true
  }
}
```

`paper.wallpaperLayer = background` y `niri.overviewMode = separate` hacen que el fondo aplicado use el namespace `skwd-paper-backdrop`, en la capa Background. En esta sesión el proceso es `skwd-wall-still` con `--layer background --namespace skwd-paper-backdrop`. La regla de niri de abajo lo mete en el backdrop.

`skwd-helm set` no existe. Para cambiar una clave en caliente, con el selector abierto: `skwd-helm ui set <clave.punteada> <valor>`. `skwd-helm ui get` tampoco existe; el valor se lee del JSON.

## Reglas de niri

Fuente y home coinciden: `dot_config/niri/clavis/layer-rules.kdl`, incluido desde `config.kdl`. Se añadieron dos reglas al bloque que ya tenía Clavis y mpvpaper. El layout ya era transparente y se dejó así.

```kdl
layer-rule {
    match namespace="^skwd-paper-backdrop$";
    place-within-backdrop true;
}
layer-rule {
    match namespace="^skwd-paper-stationary$";
    place-within-backdrop true;
}
```

`skwd-paper-backdrop` cubre el modo `separate`, que es el que está activo. `skwd-paper-stationary` cubre el modo `stationary` si más adelante se cambia `niri.overviewMode`. No hace falta una tercera regla `^skwd-paper$`: con estas claves el namespace ya es uno de los dos.

No se añadió un bloque `overview { workspace-shadow { off } }`. El snippet oficial de skwd-wall pide fusionarlo con un `overview` que ya exista; esta config no tiene ese bloque, y niri rechaza bloques duplicados.

`niri validate` pasó y la config se recargó con `niri msg action load-config-file`.

El archivo es de todo el perfil clavis. Un `chezmoi apply` posterior copia estas dos reglas a los otros usuarios clavis. No se ha hecho ese apply, ni un apply del árbol entero.

## Qué se ve

- Escritorio normal: el fondo sigue siendo la capa `clavis-wallpaper`. skwd no la sustituye.
- Overview: el backdrop puede mostrar `clavis-overview-wallpaper` y `skwd-paper-backdrop` a la vez. El que queda encima tapa al otro.
- Selector: overlay de layer-shell, namespace `skwd-wall`, capa Overlay, teclado exclusivo. El escritorio se ve en lo que el selector deja transparente. Se cierra solo al pedir el cierre. Lanzamiento: `skwd-wall-v2`, o la unidad de usuario `skwd-wall-v2-ui`.
- Modo de vista: `slices`. Es la tira horizontal de esta beta. Los números que quedaron en `pickerLayouts` para la salida Dell P2417H (`sliceHeight` 820, `expandedWidth` 380, `sliceWidth` 150, `skewOffset` 75, `sliceEdgeTilt` 40, `visibleCount` 9) son un intento abandonado de imitar otro look. El sesgo mantiene los bordes paralelos y no produce cuñas.

## Fuera de esta prueba

El abanico de cuñas a pantalla completa, con el vértice en el borde derecho y el círculo del índice, es el avance que el autor publicó el 7 de diciembre de 2026 en r/niri (`1yf9a04`). El post lo describe como la próxima versión, no como `1.0.0-beta.29`. Este beta no tiene ese modo. Sus modos son slices, depth, wall, hex, sandy, hand y collection.

Tampoco entra aquí: instalar `skwd-lens`, declarar los paquetes en `packages.json`, pasar los atajos (`Mod+W`, `Mod+Alt+0`, `Mod+Shift+1..9`) de Clavis a skwd, ni commitear las reglas de capa.

## GPU

Intel HD Graphics 530, Mesa. El selector dibuja. `skwd-helm hw-probe` marca miniaturas BC7. En esta GPU el primer frame del selector es pesado. Falta la extensión `VK_EXT_physical_device_drm`; no impidió dibujar.

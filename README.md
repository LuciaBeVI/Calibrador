# Calibrador

App de barra de menú para macOS que **compensa por software un tinte de color en la pantalla** (blancos verdosos, grises rosados, sombras cafés) y lleva un **registro de fallas** para documentar un problema de hardware.

> Hecha con ayuda de Claude Code (Anthropic). Revisa el código antes de usarla en tu equipo.

## Qué hace
- **Corrección por canal (rojo, verde, azul):** blancos, zona media, forma (gamma) y negros, aplicada con `CGSetDisplayTransferByTable`. Solo cambia la tabla de color en memoria: no toca voltajes, retroiluminación ni firmware, y se restablece al cerrar la app.
- **Tinte por zonas:** velo muy suave (izquierda/derecha, arriba/abajo) para tintes que cambian de un lado a otro de la pantalla.
- **Patrón de prueba** a pantalla completa (rampa de grises, blanco, negro, rojo, verde, azul) y **análisis de fotos** del patrón tomadas con el celular para proponer una corrección.
- **Registro de fallas** en CSV (parpadeo, «se puso verde», «volvió a normal») con hora, brillo, si la corrección estaba activa, corriente/batería y estado térmico.
- **Modos de calibración guardados** y respaldo local (opcionalmente en iCloud Drive, con interruptor).
- Inicio silencioso al abrir sesión, icono con estado y atajos globales (Control + Opción + Comando + C, K, F, G, N).
- Inversión simple de pantalla (modo oscuro tosco, por tabla de gamma).

## Compilar
Necesita las Command Line Tools de Xcode o Xcode, y macOS 13 o superior.

```bash
./build.sh                       # compila y arma build/Calibrador.app
build/Calibrador.app/Contents/MacOS/Calibrador --selftest   # autoprueba del análisis y la validación
```

La app se firma de forma ad-hoc con *hardened runtime* y sin permisos extra. No está notarizada, así que la primera vez hay que abrirla con clic derecho > Abrir.

## Seguridad y privacidad
- No usa internet (el binario no enlaza bibliotecas de red) ni pide permisos de administrador.
- No recoge datos personales: solo valores de color y el registro de fallas, en `~/Library/Application Support/Calibrador/`.
- Los archivos de respaldo se validan al leerlos: los valores se recortan a rangos seguros, para que un archivo dañado no pueda dejar la pantalla negra.

## Límites
- El software **no repara** un problema de hardware. La corrección es global; si el tinte varía por zona o por ángulo, solo se mejora, no se elimina.
- Reducir las ganancias baja el brillo máximo entre un 6 % y un 9 %.
- Los ajustes de color no existen antes de iniciar sesión.
- La extensión de Safari para modo oscuro **aún no está incluida**.

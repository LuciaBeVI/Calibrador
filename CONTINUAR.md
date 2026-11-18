# Estado y cómo continuar (18-nov-2026)

**Terminado y funcionando** (probado compilando y con `--selftest`; lo visual lo probó la usuaria):
corrección por canal, tinte por zonas, patrón de prueba, analizador de fotos, comparador con otra pantalla,
registro de fallas, modos y respaldo (Mac + iCloud opcional), mapa de la franja, velo de la franja por nivel,
copias guardadas de la franja, interruptor de la franja.

**Compilar e instalar**
```bash
./build.sh && build/Calibrador.app/Contents/MacOS/Calibrador --selftest
cp -R build/Calibrador.app /Applications/
```

**Teclas del mapa de la franja** (menú de la barra > «Mapear la franja defectuosa…»)
- ← → mueven la línea activa (Mayús rápido, Opción fino) · R / A / Espacio eligen la línea roja / azul / alternar
- ↑ ↓ cambian el nivel de gris · Intro guarda · H quita las líneas · T quita el texto · E apaga o enciende el velo
- Velo: M/V magenta↔verde · Y/B amarillo↔azul · L/O aclarar↔oscurecer (1 %, con Opción 5 %). Cada cambio se guarda para ese nivel.
- Esc sale · C activa/desactiva toda la corrección dentro del mapa.

**Posición de la franja:** de 66,9 % a 83,5 % del ancho de la pantalla (medida en pantalla de 2560×1600).

**Pendiente / ideas**
- El velo activo es uno solo; elegirlo según el tono pediría leer la pantalla (descartado por consumo y permisos).
- Informe PDF (`docs/`) sin actualizar con la franja y las últimas funciones.
- Verificar en uso real: ventanas del comparador, modos, perfil claro/oscuro, atajos.
- La pantalla del Mac tiene un fallo de hardware (parpadeo y líneas); si se cambia, apagar «Corrección activa» y «Corrección de la franja activa».

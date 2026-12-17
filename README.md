# Active Beacon

Herramienta nativa para macOS (App de barra de menú + CLI) diseñada para evitar que Microsoft Teams Desktop pase a estado **Ausente** cuando lo necesites.

## Cómo funciona

Teams Desktop detecta tu presencia consultando el temporizador real de inactividad HID de macOS (`mouse`/`keyboard`). Mantener la pantalla encendida (`caffeinate`) no basta por sí solo, porque no reinicia el contador HID.

**Active Beacon** combina:
1. **Detección inteligente de inactividad:** monitorea el tiempo real sin interacción en macOS. Mientras estás usando el Mac, no interviene.
2. **Pulsos HID sutiles con variación aleatoria (*jitter*):** solo si superas el umbral configurado (por defecto aleatorio entre **60s y 150s**), envía un micro-movimiento imperceptible (`±1px` ida y vuelta) o una pulsación inocua de tecla (`F18`, que no altera el brillo ni escribe caracteres).
3. **Anti-reposo de pantalla (`IOPMAssertion`):** impide que la pantalla se apague o el equipo entre en suspensión mientras está activo (opcional).
4. **Pausa inteligente y seguridad de batería:** pausa automáticamente si bloqueas la pantalla o (opcionalmente) si Microsoft Teams no está abierto, evalúa expiración al despertar del reposo (`didWake`) y puede auto-apagarse con batería baja (`≤20%`).
5. **Control unificado GUI + CLI:** la app de barra de menú (`ActiveBeacon.app`) expone un socket Unix privado (`~/Library/Caches/ActiveBeacon/c.sock`), por lo que el CLI controla exactamente la misma sesión en vivo.

## Requisitos

- macOS 14.0+ (Swift 6 / Xcode Command Line Tools)
- **Permiso de Accesibilidad** (una sola vez): requerido por macOS para enviar eventos HID (`CGEvent`) desde la app o terminal.
  - Ajustes del Sistema → Privacidad y seguridad → Accesibilidad → habilitar **Active Beacon** (y tu terminal si usas `active-beacon run`).

## Compilar, firmar e instalar

```bash
# (Opcional, recomendado una sola vez) Crear certificado local estable para conservar Accesibilidad entre compilaciones
make setup-signing

# Ejecutar pruebas unitarias (Swift Testing)
make test

# Compilar app (con AppIcon.icns) + CLI en ./dist/
make app

# Instalar en ~/Applications/ActiveBeacon.app y ~/.local/bin/active-beacon (o /usr/local/bin)
make install
```

## Uso desde la barra de menú

- **Clic izquierdo** en el icono de la barra de menú: abre el panel con estado en vivo, botón Activar/Desactivar, temporizadores rápidos (`Indefinido`, `30m`, `1h`, `2h`, `4h`, `Hasta HH:MM`), botones `+15m` / `+30m` para extender sesiones y ajustes (incluyendo *Abrir al iniciar sesión* y *Solo si Teams está abierto*).
- **Clic derecho** (o **`⌥ + clic`**): alterna Activar/Desactivar directamente con un solo clic.

## Uso desde la terminal (CLI)

```bash
# Activar (inicia ActiveBeacon.app en segundo plano si no estaba abierta)
active-beacon on

# Activar con temporizador o solo mientras Teams esté abierto
active-beacon on --for 1h30m --only-teams
active-beacon on --until 18:00 --low-battery

# Extender la sesión actual en 15 minutos
active-beacon extend 15m

# Activar usando tecla F18 en lugar de micro-movimiento de ratón
active-beacon on --mode key

# Alternar estado
active-beacon toggle

# Ver estado actual (o en JSON)
active-beacon status
active-beacon status --json

# Desactivar manteniendo el icono en la barra de menú
active-beacon off

# Cerrar la app por completo
active-beacon quit

# Ejecutar en primer plano solo en la terminal (sin GUI, Ctrl+C para salir)
active-beacon run --for 45m
```

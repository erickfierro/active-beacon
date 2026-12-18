# Active Beacon

![macOS](https://img.shields.io/badge/macOS-14.0%2B-000000?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Dependencies](https://img.shields.io/badge/Dependencias-0-2EA44F?style=flat-square)
![License](https://img.shields.io/badge/Licencia-GPL--3.0-blue?style=flat-square)

Utilidad nativa para macOS (**app de barra de menú + CLI sincronizado**) escrita en Swift 6 para mantener activa tu sesión y evitar que aplicaciones como **Microsoft Teams Desktop** pasen a estado *Ausente* cuando no estás tocando el teclado o el ratón.

---

## Características principales

- **GUI + CLI sincronizados en vivo:** controla exactamente la misma sesión desde el icono en la barra de menú (`ActiveBeacon.app`) o desde la terminal (`active-beacon`), comunicados mediante un socket Unix privado.
- **No interfiere mientras trabajas:** monitorea la inactividad real del sistema (`CGEventSource`) y solo emite un pulso si superas un umbral aleatorio (*jitter*).
- **Dos modos de pulso configurables:**
  - `mouse`: micro-movimiento de `±1px` ida y vuelta dentro de la pantalla activa bajo el cursor (no devuelve el cursor si justo comenzaste a moverlo).
  - `key`: pulsación inocua de `F18` (no modifica brillo ni volumen ni escribe caracteres).
- **Anti-reposo nativo (`IOPMAssertion`):** evita que la pantalla se apague mientras está activo.
- **Pausas inteligentes:**
  - Pausa y libera la aserción de energía automáticamente al **bloquear la pantalla** (`⌃⌘Q`).
  - Modo opcional **"Solo si Teams está abierto"** (`com.microsoft.teams2` / `com.microsoft.teams`).
  - Comprobación inmediata al **despertar del reposo** (`didWake`) para expirar temporizadores vencidos.
- **Protección de batería:** desactivación automática opcional en MacBooks cuando la batería baja de un umbral configurable (20% por defecto) sin cargador conectado.
- **Temporizadores y extensión rápida:** presets de `Indefinido`, `30m`, `1h`, `2h`, `4h`, `Hasta HH:MM` (configurable) y botones `+15m` / `+30m` en la barra de progreso.
- **Abrir al iniciar sesión:** integración nativa con `SMAppService.mainApp`.
- **Consumo mínimo (~0.0% CPU en segundo plano):** la interfaz SwiftUI se desmonta al cerrar el popover y los chequeos se espacian adaptativamente.

---

## Cómo funciona

Microsoft Teams Desktop determina tu estado consultando el temporizador de inactividad HID de macOS (movimientos de ratón y pulsaciones de teclado). Herramientas como `caffeinate` mantienen la pantalla encendida, pero **no reinician el contador HID**, por lo que Teams igualmente te marca como *Ausente* tras ~5 minutos.

**Active Beacon** resuelve esto combinando una aserción de energía (`PreventUserIdleDisplaySleep`) con pulsos HID mínimos únicamente cuando el sistema registra inactividad real por encima de tu rango aleatorio (por defecto `60s – 150s`).

---

## Requisitos

- **macOS 14.0** o superior.
- **Swift 6 / Xcode Command Line Tools** para compilar desde el código fuente.
- **Permiso de Accesibilidad** en macOS (necesario para consultar e inyectar eventos `CGEvent`):
  - **Ajustes del Sistema → Privacidad y seguridad → Accesibilidad** → activar **Active Beacon** (y tu terminal si utilizas `active-beacon run`).

---

## Instalación y compilación

```bash
# 1. Clonar el repositorio
git clone https://github.com/erickfierro/active-beacon.git
cd active-beacon

# 2. (Opcional, recomendado una sola vez) Crear certificado local estable
#    Evita tener que volver a conceder permiso de Accesibilidad cada vez que recompiles
make setup-signing

# 3. Compilar app (con AppIcon.icns) + CLI e instalar en ~/Applications y ~/.local/bin (o /usr/local/bin)
make install
```

Otros comandos útiles del `Makefile`:

```bash
make test    # Ejecuta la suite de pruebas en Swift Testing
make app     # Genera únicamente los binarios y el bundle en ./dist/
make clean   # Limpia .build/ y dist/
```

---

## Uso

### Desde la barra de menú

- **Clic izquierdo** en el icono: abre el popover con el interruptor principal, duración/cuenta regresiva, `+15m` / `+30m`, métricas en vivo (`Inactivo`, `Pulsos`, `Sesión`) y acceso a **Ajustes…**.
- **Clic derecho** (u `⌥ + clic`): activa o desactiva al instante sin abrir el panel.
- **Atajos:** `⌘,` abre o enfoca la ventana nativa de **Ajustes**, `⌘W` la cierra y `⌘Q` cierra la app.

### Desde la terminal (CLI)

| Comando | Descripción |
| :--- | :--- |
| `active-beacon on [opciones]` | Activa el beacon (inicia `ActiveBeacon.app` en segundo plano si no estaba abierta) |
| `active-beacon off` | Desactiva el beacon manteniendo el icono en la barra de menú |
| `active-beacon toggle [opciones]` | Alterna entre activo e inactivo |
| `active-beacon extend <duración>` | Extiende la sesión actual (ej. `15m`, `1h`) |
| `active-beacon status [--json]` | Muestra el estado, temporizador, batería, Teams y permisos |
| `active-beacon config [opciones]` | Actualiza la configuración en vivo |
| `active-beacon run [opciones]` | Ejecuta el beacon directamente en primer plano en la terminal (sin GUI) |
| `active-beacon quit` | Cierra `ActiveBeacon.app` por completo |

Ejemplos:

```bash
# Activar por 1 hora y 30 minutos solo mientras Teams esté abierto
active-beacon on --for 1h30m --only-teams

# Activar hasta las 18:00 con apagado automático si la batería baja del 20%
active-beacon on --until 18:00 --low-battery

# Extender la sesión actual 15 minutos más
active-beacon extend 15m

# Usar tecla F18 con perfil relajado (120–210s)
active-beacon on --mode key --min-idle 120 --max-idle 210

# Consultar estado en JSON
active-beacon status --json

# Modo terminal sin GUI (Ctrl+C para detener)
active-beacon run --for 45m
```

---

## Arquitectura y seguridad

```text
active-beacon/
├── Sources/
│   ├── BeaconCore/        # Motor, monitores HID/Energía/Teams/Batería y socket Unix
│   ├── ActiveBeaconApp/   # App nativa de barra de menú (AppKit + SwiftUI)
│   └── ActiveBeaconCLI/   # CLI sincronizado + modo standalone
├── Tests/
│   └── BeaconCoreTests/   # Pruebas unitarias y de IPC con Swift Testing
└── scripts/               # Empaquetado, icono (.icns), firma local e instalación atómica
```

- **IPC seguro:** el servidor escucha en un directorio privado del usuario con permisos `0700` (`~/Library/Caches/ActiveBeacon/c.sock`), valida propiedad del socket (`lstat`), verifica el UID del cliente conectado (`getpeereid`), rechaza symlinks y limita concurrencia y timeouts.
- **Sin dependencias externas:** construido íntegramente con frameworks nativos de Apple (`AppKit`, `SwiftUI`, `CoreGraphics`, `IOKit`, `ServiceManagement`).

---

## Licencia

Distribuido bajo la licencia **GNU General Public License v3.0**. Consulta el archivo [LICENSE](LICENSE) para más detalles.

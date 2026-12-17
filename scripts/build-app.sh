#!/usr/bin/env bash
set -Eeuo pipefail

STAGE_DIR=""

cleanup() {
  if [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" ]]; then
    rm -rf "$STAGE_DIR"
  fi
}

on_error() {
  local line="$1"
  printf 'Error: build-app.sh falló en la línea %s.\n' "$line" >&2
}

trap cleanup EXIT
trap 'on_error $LINENO' ERR

require_cmd() {
  local cmd="$1"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    printf 'Error: comando requerido no encontrado: %s\n' "$cmd" >&2
    exit 1
  fi
}

resolve_signing_identity() {
  if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    printf '%s\n' "$CODESIGN_IDENTITY"
    return 0
  fi

  local local_cert="ActiveBeacon Local Signing"
  if command -v security >/dev/null 2>&1; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"$local_cert\""; then
      printf '%s\n' "$local_cert"
      return 0
    fi
  fi

  printf '%s\n' "-"
}

main() {
  require_cmd swift
  require_cmd codesign
  require_cmd mktemp
  require_cmd iconutil

  local root_dir dist_dir app_bundle bin_dir app_bin cli_bin
  local staged_app contents_dir macos_dir resources_dir staged_cli backup_app
  local sign_identity

  root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  dist_dir="$root_dir/dist"
  app_bundle="$dist_dir/ActiveBeacon.app"

  cd "$root_dir"

  printf 'Compilando binarios en modo release...\n'
  swift build -c release

  bin_dir="$(swift build -c release --show-bin-path)"
  app_bin="$bin_dir/ActiveBeaconApp"
  cli_bin="$bin_dir/active-beacon"

  if [[ ! -x "$app_bin" ]]; then
    printf 'Error: no se encontró el ejecutable %s\n' "$app_bin" >&2
    exit 1
  fi
  if [[ ! -x "$cli_bin" ]]; then
    printf 'Error: no se encontró el ejecutable %s\n' "$cli_bin" >&2
    exit 1
  fi

  STAGE_DIR="$(mktemp -d)"
  staged_app="$STAGE_DIR/ActiveBeacon.app"
  contents_dir="$staged_app/Contents"
  macos_dir="$contents_dir/MacOS"
  resources_dir="$contents_dir/Resources"

  mkdir -p "$macos_dir" "$resources_dir"
  cp "$app_bin" "$macos_dir/ActiveBeaconApp"
  chmod 755 "$macos_dir/ActiveBeaconApp"

  printf 'Generando icono de aplicación (AppIcon.icns)...\n'
  swift "$root_dir/scripts/generate-icon.swift" "$resources_dir/AppIcon.icns"

  cat > "$contents_dir/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>es</string>
  <key>CFBundleExecutable</key>
  <string>ActiveBeaconApp</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.activebeacon.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Active Beacon</string>
  <key>CFBundleDisplayName</key>
  <string>Active Beacon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.2.0</string>
  <key>CFBundleVersion</key>
  <string>2</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

  sign_identity="$(resolve_signing_identity)"
  if [[ "$sign_identity" == "-" ]]; then
    printf 'Firmando ActiveBeacon.app (firma ad-hoc local; ejecuta '\''make setup-signing'\'' para conservar Accesibilidad)...\n'
  else
    printf 'Firmando ActiveBeacon.app con certificado '\''%s'\''...\n' "$sign_identity"
  fi
  codesign --force --deep --sign "$sign_identity" "$staged_app"

  staged_cli="$STAGE_DIR/active-beacon"
  cp "$cli_bin" "$staged_cli"
  chmod 755 "$staged_cli"

  mkdir -p "$dist_dir"
  backup_app="$STAGE_DIR/ActiveBeacon.app.bak"
  if [[ -e "$app_bundle" ]]; then
    mv "$app_bundle" "$backup_app"
  fi
  mv "$staged_app" "$app_bundle"
  mv -f "$staged_cli" "$dist_dir/active-beacon"

  printf 'Listo:\n'
  printf '  App: %s\n' "$app_bundle"
  printf '  CLI: %s/active-beacon\n' "$dist_dir"
}

main "$@"

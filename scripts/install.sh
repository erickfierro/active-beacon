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
  printf 'Error: install.sh falló en la línea %s.\n' "$line" >&2
}

trap cleanup EXIT
trap 'on_error $LINENO' ERR

stop_running_app_if_needed() {
  local root_dir="$1"
  if ! command -v pgrep >/dev/null 2>&1; then
    return 0
  fi

  if pgrep -x ActiveBeaconApp >/dev/null 2>&1; then
    printf 'Cerrando instancia en ejecución de ActiveBeacon.app...\n'
    if [[ -x "$root_dir/dist/active-beacon" ]]; then
      "$root_dir/dist/active-beacon" quit >/dev/null 2>&1 || true
    elif command -v active-beacon >/dev/null 2>&1; then
      active-beacon quit >/dev/null 2>&1 || true
    fi

    local attempts=0
    while pgrep -x ActiveBeaconApp >/dev/null 2>&1 && (( attempts < 20 )); do
      sleep 0.1
      attempts=$((attempts + 1))
    done

    if pgrep -x ActiveBeaconApp >/dev/null 2>&1; then
      pkill -x ActiveBeaconApp >/dev/null 2>&1 || true
      sleep 0.2
    fi
  fi
}

main() {
  local root_dir app_dest cli_dest_dir staged_app backup_app staged_cli

  root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  "$root_dir/scripts/build-app.sh"

  stop_running_app_if_needed "$root_dir"

  STAGE_DIR="$(mktemp -d)"

  mkdir -p "$HOME/Applications"
  app_dest="$HOME/Applications/ActiveBeacon.app"
  staged_app="$STAGE_DIR/ActiveBeacon.app"
  cp -R "$root_dir/dist/ActiveBeacon.app" "$staged_app"

  backup_app="$STAGE_DIR/ActiveBeacon.app.bak"
  if [[ -e "$app_dest" ]]; then
    mv "$app_dest" "$backup_app"
  fi
  mv "$staged_app" "$app_dest"

  if [[ -d "/usr/local/bin" && -w "/usr/local/bin" ]]; then
    cli_dest_dir="/usr/local/bin"
  else
    cli_dest_dir="$HOME/.local/bin"
    mkdir -p "$cli_dest_dir"
  fi

  staged_cli="$STAGE_DIR/active-beacon"
  cp "$root_dir/dist/active-beacon" "$staged_cli"
  chmod 755 "$staged_cli"
  mv -f "$staged_cli" "$cli_dest_dir/active-beacon"

  if [[ -d "$root_dir/dist" ]]; then
    rm -rf "$root_dir/dist"
  fi

  printf '\nInstalación completada:\n'
  printf '  App instalada en: %s\n' "$app_dest"
  printf '  CLI instalado en: %s/active-beacon\n' "$cli_dest_dir"

  if [[ ":$PATH:" != *":$cli_dest_dir:"* ]]; then
    printf '\nNota: '\''%s'\'' no está en tu PATH actual.\n' "$cli_dest_dir"
    printf 'Agrégalo en ~/.zshrc:\n'
    printf '  export PATH="%s:$PATH"\n' "$cli_dest_dir"
  fi
}

main "$@"

#!/usr/bin/env bash
set -Eeuo pipefail

WORK_DIR=""

cleanup() {
  if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]]; then
    rm -rf "$WORK_DIR"
  fi
}

on_error() {
  local line="$1"
  printf 'Error: setup-signing.sh falló en la línea %s.\n' "$line" >&2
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

main() {
  require_cmd openssl
  require_cmd security
  require_cmd mktemp

  local cert_name="ActiveBeacon Local Signing"
  local keychain="$HOME/Library/Keychains/login.keychain-db"

  if security find-identity -v -p codesigning "$keychain" 2>/dev/null | grep -Fq "\"$cert_name\""; then
    printf 'El certificado '\''%s'\'' ya existe y es válido para firma de código.\n' "$cert_name"
    exit 0
  fi

  WORK_DIR="$(mktemp -d)"
  local conf_file="$WORK_DIR/openssl.cnf"
  local key_file="$WORK_DIR/key.pem"
  local cert_file="$WORK_DIR/cert.pem"
  local p12_file="$WORK_DIR/cert.p12"
  local p12_pass="activebeacon-local-tmp"

  cat > "$conf_file" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_distinguished_name
x509_extensions    = codesign_ext
prompt             = no

[ req_distinguished_name ]
CN = $cert_name

[ codesign_ext ]
keyUsage         = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
basicConstraints = critical,CA:false
EOF

  printf 'Generando certificado autofirmado '\''%s'\''...\n' "$cert_name"
  openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$key_file" \
    -out "$cert_file" \
    -days 3650 \
    -config "$conf_file" >/dev/null 2>&1

  local legacy_flag=()
  if openssl version 2>/dev/null | grep -q '^OpenSSL 3'; then
    legacy_flag=(-legacy)
  fi

  openssl pkcs12 -export \
    "${legacy_flag[@]}" \
    -out "$p12_file" \
    -inkey "$key_file" \
    -in "$cert_file" \
    -passout "pass:$p12_pass" >/dev/null 2>&1

  printf 'Importando certificado en el Llavero de inicio de sesión...\n'
  security import "$p12_file" \
    -k "$keychain" \
    -P "$p12_pass" \
    -T /usr/bin/codesign

  printf 'Configurando confianza para firma de código (puede pedir tu contraseña de macOS)...\n'
  security add-trusted-cert -d -r trustRoot -p codeSign -k "$keychain" "$cert_file"

  if security find-identity -v -p codesigning "$keychain" 2>/dev/null | grep -Fq "\"$cert_name\""; then
    printf '\nListo: '\''%s'\'' quedó configurado.\n' "$cert_name"
    printf 'Las próximas ejecuciones de `make install` firmarán con este certificado estable.\n'
  else
    printf 'Aviso: el certificado se importó, pero no aparece como identidad confiable aún.\n' >&2
    printf 'Abre Acceso a Llaveros y verifica que '\''%s'\'' confíe en Firma de código.\n' "$cert_name" >&2
    exit 1
  fi
}

main "$@"

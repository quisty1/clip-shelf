#!/bin/bash
set -euo pipefail
umask 077

SIGNING_DIR="$HOME/Library/Application Support/ClipShelf Signing"
KEYCHAIN="$SIGNING_DIR/signing.keychain-db"
if [[ -f "$KEYCHAIN" && -f "$SIGNING_DIR/password" ]]; then
    printf 'ClipShelf already has a local signing identity.\n'
    exit 0
fi

mkdir -p -- "$(dirname -- "$SIGNING_DIR")"
mkdir -- "$SIGNING_DIR"
TEMP_DIR=''
cleanup() {
    if [[ -n "$TEMP_DIR" ]]; then rm -rf -- "$TEMP_DIR"; fi
    if [[ ! -f "$SIGNING_DIR/password" ]]; then
        if [[ -f "$KEYCHAIN" ]]; then /usr/bin/security delete-keychain "$KEYCHAIN"; fi
        rmdir -- "$SIGNING_DIR"
    fi
}
trap cleanup EXIT
TEMP_DIR="$(mktemp -d)"
PASSWORD="$(/usr/bin/openssl rand -hex 32)"

/usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
    -subj '/CN=ClipShelf Local Code Signing' \
    -addext 'basicConstraints=critical,CA:FALSE' -addext 'keyUsage=critical,digitalSignature' \
    -addext 'extendedKeyUsage=codeSigning' -keyout "$TEMP_DIR/key.pem" -out "$TEMP_DIR/cert.pem"
/usr/bin/openssl pkcs12 -export -inkey "$TEMP_DIR/key.pem" -in "$TEMP_DIR/cert.pem" \
    -out "$TEMP_DIR/identity.p12" -passout "pass:$PASSWORD"
/usr/bin/security create-keychain -p "$PASSWORD" "$KEYCHAIN"
/usr/bin/security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
/usr/bin/security import "$TEMP_DIR/identity.p12" -k "$KEYCHAIN" -f pkcs12 -P "$PASSWORD" -x -T /usr/bin/codesign
/usr/bin/security set-key-partition-list -S apple-tool:,apple: -s -t private -k "$PASSWORD" "$KEYCHAIN" >/dev/null
printf '%s\n' "$PASSWORD" > "$TEMP_DIR/password"
mv -- "$TEMP_DIR/password" "$SIGNING_DIR/password"

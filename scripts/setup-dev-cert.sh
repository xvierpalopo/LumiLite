#!/usr/bin/env bash
# One-time: creates a self-signed "LumiLite Dev" code-signing identity in the login keychain.
# scripts/bundle-app.sh picks it up automatically, so every rebuild has the same signature
# and Keychain "Always Allow" stays valid. Safe to re-run: exits if the identity exists.
set -euo pipefail

NAME="LumiLite Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
case "$IDENTITIES" in
  *"\"$NAME\""*)
    echo "\"$NAME\" already exists."
    exit 0
    ;;
esac

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS="$(openssl rand -hex 12)"

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -subj "/CN=$NAME" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" \
  -addext "basicConstraints=critical,CA:false" 2>/dev/null

# -legacy (OpenSSL 3+) keeps the .p12 readable by `security import`; LibreSSL has no such flag.
LEGACY=""
PKCS12_HELP="$(openssl pkcs12 -help 2>&1 || true)"
case "$PKCS12_HELP" in
  *-legacy*) LEGACY="-legacy" ;;
esac
# shellcheck disable=SC2086
openssl pkcs12 -export $LEGACY -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$NAME" -out "$TMP/id.p12" -passout "pass:$PASS"

security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
# Trust for code signing only (macOS asks for your login password once).
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

CREATED_IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
printf '%s\n' "$CREATED_IDENTITIES" | grep -F "\"$NAME\"" \
  && echo "Done. Rebuild with: bash scripts/bundle-app.sh (first launch: choose Always Allow once)."

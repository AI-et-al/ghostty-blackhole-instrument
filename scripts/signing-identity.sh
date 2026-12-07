#!/bin/bash
# Make a self-signed code-signing identity in the login keychain. Run once.
#
# macOS ties a permission (Screen Recording, for the overlay) to the signature of
# the app it was given to. An ad-hoc signature is different after every build, so
# every build loses the permission. A build signed with one fixed certificate is
# the same app to macOS each time, and keeps it.
#
# The certificate vouches for nothing: no Mac trusts it, this one included. It only
# gives the builds a stable name. To remove it, delete the certificate and its
# private key, both named as below, in Keychain Access.
set -euo pipefail

NAME="${BLACKHOLE_SIGN_IDENTITY:-Blackhole Instrument Local Signing}"
KEYCHAIN="$(security default-keychain -d user | sed -e 's/^ *"//' -e 's/"$//')"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "already in the keychain: $NAME"
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# The .p12 exists only to carry the key into the keychain; its password dies with it.
PASS="$(/usr/bin/openssl rand -hex 16)"

cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
  -out "$TMP/identity.p12" -passout "pass:$PASS"
security import "$TMP/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

echo "made a signing identity in $KEYCHAIN: $NAME"
echo "The first build that signs with it may ask for the keychain password: choose Always Allow."

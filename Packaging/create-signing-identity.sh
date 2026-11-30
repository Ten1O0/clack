#!/bin/bash
# Crea una identidad de firma de código autofirmada y estable en el llavero de inicio de sesión.
# Con la misma identidad en cada compilación, macOS reconoce las versiones nuevas de Clack como
# la misma app y conserva el permiso de Monitorización de entrada.
set -euo pipefail

name="${CLACK_CERT_NAME:-Clack Local}"
keychain="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning "$keychain" | grep -qF "\"$name\""; then
    printf 'La identidad "%s" ya existe en el llavero de inicio de sesión.\n' "$name"
    exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cat > "$work/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
    -config "$work/cert.cnf" -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
password="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$name" \
    -out "$work/identity.p12" -passout "pass:$password"

# Solo codesign puede usar la clave sin preguntar.
security import "$work/identity.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign >/dev/null

printf 'macOS pedirá tu contraseña para confiar en el certificado "%s" al firmar código.\n' "$name"
security add-trusted-cert -r trustRoot -p codeSign -k "$keychain" "$work/cert.pem"

security find-identity -v -p codesigning "$keychain" | grep -F "\"$name\""
printf 'Listo. Packaging/build-app.sh firmará Clack con "%s".\n' "$name"

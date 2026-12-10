#!/bin/bash
# Crea (una sola vez) un certificado de firma propio en tu Llavero. Con él, macOS reconoce siempre la app como la misma
# y deja de pedir de nuevo los permisos (Descargas, Llavero…) cada vez que la recompilas.
# Uso:  ./distribution/crear-firma-local.sh      (te pedirá la contraseña de tu Mac para confiar en el certificado)
set -euo pipefail
NAME="ZarpaFTP Local Signing"
if security find-identity -v -p codesigning | grep -q "${NAME}"; then
  echo "Ya existe la firma «${NAME}». Nada que hacer."; exit 0
fi
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/o.cnf" <<CNF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=${NAME}
[ext]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
basicConstraints=critical,CA:false
CNF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/o.cnf" -keyout "$TMP/k.pem" -out "$TMP/c.pem" 2>/dev/null
# Cifrado clásico (3DES + SHA1): el "security" de macOS no sabe importar los .p12 que OpenSSL 3 crea por defecto.
openssl pkcs12 -export -inkey "$TMP/k.pem" -in "$TMP/c.pem" -out "$TMP/c.p12" -passout pass:zarpa \
  -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
security import "$TMP/c.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P zarpa -T /usr/bin/codesign
security add-trusted-cert -p codeSign -k "$HOME/Library/Keychains/login.keychain-db" "$TMP/c.pem"
echo "Listo. Desde ahora build-release.sh firmará con «${NAME}»."
security find-identity -v -p codesigning | grep "${NAME}" || echo "Aviso: no aparece como identidad válida; abre Acceso a Llaveros y marca el certificado como «Confiar siempre» para firmar código."

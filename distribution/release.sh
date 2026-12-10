#!/bin/bash
# Actualiza desde GitHub, compila en Release y crea el DMG de una vez.  Uso, desde la raíz del repositorio:  ./distribution/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."
git pull --ff-only
./distribution/build-release.sh
./distribution/make-dmg.sh

# Copia de seguridad privada en la web (no se ofrece ni se enlaza desde ningún sitio). Usa el mismo token que Órbita:
# variable ORBITA_RELEASE_TOKEN o archivo ~/.orbita-release-token. Si falta o falla, solo avisa: el DMG local ya está hecho.
# Para no subir:  ./distribution/release.sh --local
URL="https://davidvazguijarro.es/proyectos/zarpaftp/copia.php"
TOKEN="${ORBITA_RELEASE_TOKEN:-}"
[ -z "$TOKEN" ] && [ -f "$HOME/.orbita-release-token" ] && TOKEN="$(tr -d '[:space:]' < "$HOME/.orbita-release-token")"
if [ "${1:-}" = "--local" ]; then
  echo "Solo local: no se sube la copia a la web."
elif [ -z "$TOKEN" ]; then
  echo "Aviso: no hay token, así que no se ha subido la copia de seguridad a la web (guárdalo en ~/.orbita-release-token)."
else
  PLIST="build/Build/Products/Release/ZarpaFTP.app/Contents/Info.plist"
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
  BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
  echo "Subiendo copia de seguridad a la web (ZarpaFTP $VERSION, compilación $BUILD)…"
  RESP="$(curl -sS --fail-with-body -m 900 -X POST "$URL" -F "token=$TOKEN" -F "version=$VERSION" -F "build=$BUILD" -F "file=@ZarpaFTP.dmg" 2>&1 || true)"
  case "$RESP" in
    *'"ok":true'*) echo "Copia subida: $RESP" ;;
    *) echo "Aviso: la copia de seguridad NO se ha subido. Respuesta: $RESP" ;;
  esac
fi
open -R "$(ls -d *.dmg | head -1)"

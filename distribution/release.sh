#!/bin/bash
# Actualiza desde GitHub, compila en Release y crea el DMG de una vez.  Uso, desde la raíz del repositorio:  ./distribution/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."
git pull --ff-only
./distribution/build-release.sh
./distribution/make-dmg.sh

# Copia de seguridad privada en la web (misma ruta que las versiones de Órbita, pero otra carpeta y solo visible en el panel).
# Usa el mismo token que Órbita: variable ORBITA_RELEASE_TOKEN o archivo ~/.orbita-release-token. Si falta o falla, solo avisa:
# el DMG local ya está hecho.  Para no subir:  ./distribution/release.sh --local
URL="https://davidvazguijarro.es/proyectos/orbita/publicar.php"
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
  # Changelog: commits desde la última copia subida (o los últimos 15 la primera vez)
  MARK="$HOME/.zarpaftp-ultima-copia"; HEAD_SHA="$(git rev-parse --short HEAD)"; LAST=""
  [ -f "$MARK" ] && LAST="$(tr -d '[:space:]' < "$MARK")"
  if [ -n "$LAST" ] && git cat-file -e "$LAST^{commit}" 2>/dev/null; then RANGE="$LAST..HEAD"; else RANGE="-15"; fi
  NOTES="Commit $HEAD_SHA ($(date '+%d/%m/%Y %H:%M'))"$'\n'"$(git log --pretty='- %s' $RANGE 2>/dev/null | head -40)"
  echo "Subiendo copia de seguridad a la web (ZarpaFTP $VERSION, compilación $BUILD)…"
  RESP="$(curl -sS --fail-with-body -m 900 -X POST "$URL" -F "token=$TOKEN" -F "producto=zarpaftp" -F "version=$VERSION" -F "build=$BUILD" \
    --form-string "notes=$NOTES" -F "file=@ZarpaFTP.dmg" 2>&1 || true)"
  case "$RESP" in
    *'"ok":true'*) echo "Copia subida; la verás en el panel, pestaña Versiones."; echo "$HEAD_SHA" > "$MARK" ;;
    *) echo "Aviso: la copia de seguridad NO se ha subido. Respuesta: $RESP" ;;
  esac
fi
open -R "$(ls -d *.dmg | head -1)"

#!/bin/bash
# Actualiza desde GitHub, pregunta la versión, compila en Release, crea el DMG y guarda una copia de seguridad privada en la web.
# Uso, desde la raíz del repositorio:  ./distribution/release.sh           (pregunta la versión, compila y sube la copia)
#                                      ./distribution/release.sh --local   (solo compila con la versión del proyecto, no sube nada)
# Para consultar y subir hace falta el token: variable ORBITA_RELEASE_TOKEN o archivo ~/.orbita-release-token (el mismo que Órbita).
# La copia va a la misma ruta que las versiones de Órbita, pero a otra carpeta, y solo se ve en el panel (pestaña Versiones).
set -euo pipefail
cd "$(dirname "$0")/.."
URL="https://davidvazguijarro.es/proyectos/orbita/publicar.php"
LOCAL=0; [ "${1:-}" = "--local" ] && LOCAL=1
REEMPLAZAR=0

TOKEN="${ORBITA_RELEASE_TOKEN:-}"
[ -z "$TOKEN" ] && [ -f "$HOME/.orbita-release-token" ] && TOKEN="$(tr -d '[:space:]' < "$HOME/.orbita-release-token")"

git pull --ff-only

# ---- Versión ----
if [ "$LOCAL" = "0" ] && [ -n "$TOKEN" ]; then
  STATE="$(curl -sS -m 30 -X POST "$URL" -F "token=$TOKEN" -F "producto=zarpaftp" -F "accion=estado" || true)"
  CUR_V="$(printf '%s' "$STATE" | sed -n 's/.*"mas_alta":{"version":"\([^"]*\)","build":\([0-9]*\)}.*/\1/p')"
  CUR_B="$(printf '%s' "$STATE" | sed -n 's/.*"mas_alta":{"version":"\([^"]*\)","build":\([0-9]*\)}.*/\2/p')"
  if ! printf '%s' "$STATE" | grep -q '"ok":true'; then
    echo "No se pudo consultar la versión guardada: $STATE"
    echo "(Si el servidor aún no tiene los archivos nuevos, súbelos primero. Con --local compila sin consultar.)"; exit 1
  fi
  if [ -z "$CUR_V" ]; then
    echo "Todavía no hay ninguna versión guardada en la web."
    read -r -p "Versión que vas a compilar (por ejemplo 1.0.0): " NEW_V
    [[ "$NEW_V" =~ ^[0-9]{1,3}\.[0-9]{1,3}(\.[0-9]{1,3})?$ ]] || { echo "Formato no válido. Usa por ejemplo 1.0.0"; exit 1; }
    read -r -p "Compilación [Intro = 1]: " ASK_B
    NEW_B="${ASK_B:-1}"
    [[ "$NEW_B" =~ ^[0-9]{1,6}$ ]] && [ "$NEW_B" -ge 1 ] || { echo "La compilación debe ser un número."; exit 1; }
  else
    echo "Última versión guardada: $CUR_V (compilación $CUR_B)"
    read -r -p "Versión nueva (mayor que $CUR_V; si repites $CUR_V la sustituyes): " NEW_V
    [[ "$NEW_V" =~ ^[0-9]{1,3}\.[0-9]{1,3}(\.[0-9]{1,3})?$ ]] || { echo "Formato no válido. Usa por ejemplo 1.0.1"; exit 1; }
    if [ "$NEW_V" = "$CUR_V" ]; then
      read -r -p "La $CUR_V ya está guardada. ¿Quieres SUSTITUIR su copia por esta compilación? (s/N): " OK
      [[ "$OK" =~ ^[sSyY]$ ]] || { echo "Cancelado. No se ha hecho nada."; exit 1; }
      REEMPLAZAR=1
      read -r -p "Compilación [Intro = mantener la $CUR_B]: " ASK_B
      NEW_B="${ASK_B:-$CUR_B}"
      [[ "$NEW_B" =~ ^[0-9]{1,6}$ ]] && [ "$NEW_B" -ge 1 ] || { echo "La compilación debe ser un número."; exit 1; }
      if [ "$NEW_B" -ne "$CUR_B" ]; then echo "Se cambiará la compilación de $CUR_B a $NEW_B."; fi
    else
      HIGHEST="$(printf '%s\n%s\n' "$CUR_V" "$NEW_V" | sort -V | tail -n 1)"
      if [ "$HIGHEST" != "$NEW_V" ]; then
        echo "Error: la $NEW_V es inferior a la $CUR_V ya guardada. No se puede guardar una versión más baja."
        exit 1
      fi
      read -r -p "Compilación [Intro = $((CUR_B + 1))]: " ASK_B
      NEW_B="${ASK_B:-$((CUR_B + 1))}"
      [[ "$NEW_B" =~ ^[0-9]{1,6}$ ]] || { echo "La compilación debe ser un número."; exit 1; }
      if [ "$NEW_B" -le "$CUR_B" ]; then
        echo "Error: la compilación debe ser mayor que la $CUR_B de la última versión guardada."
        exit 1
      fi
    fi
  fi
  export ZARPAFTP_VERSION="$NEW_V" ZARPAFTP_BUILD="$NEW_B"
  echo "Se compilará la versión $NEW_V (compilación $NEW_B)."
fi

./distribution/build-release.sh
./distribution/make-dmg.sh

PLIST="build/Build/Products/Release/ZarpaFTP.app/Contents/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
echo "Versión $VERSION (compilación $BUILD)"
open -R "$(ls -d *.dmg | head -1)"

[ "$LOCAL" = "1" ] && { echo "Solo local: no se sube la copia a la web."; exit 0; }
if [ -z "$TOKEN" ]; then
  echo "Aviso: no hay token, así que no se ha subido la copia de seguridad (guárdalo en ~/.orbita-release-token)."
  exit 0
fi

# Changelog: commits desde la última copia subida (o los últimos 15 la primera vez)
MARK="$HOME/.zarpaftp-ultima-copia"; HEAD_SHA="$(git rev-parse --short HEAD)"; LAST=""
[ -f "$MARK" ] && LAST="$(tr -d '[:space:]' < "$MARK")"
if [ -n "$LAST" ] && git cat-file -e "$LAST^{commit}" 2>/dev/null; then RANGE="$LAST..HEAD"; else RANGE="-15"; fi
NOTES="Commit $HEAD_SHA ($(date '+%d/%m/%Y %H:%M'))"$'\n'"$(git log --pretty='- %s' $RANGE 2>/dev/null | head -40)"
echo "Subiendo copia de seguridad a la web…"
RESP="$(curl -sS --fail-with-body -m 900 -X POST "$URL" -F "token=$TOKEN" -F "producto=zarpaftp" -F "version=$VERSION" -F "build=$BUILD" \
  -F "reemplazar=$REEMPLAZAR" --form-string "notes=$NOTES" -F "file=@ZarpaFTP.dmg" 2>&1 || true)"
case "$RESP" in
  *'"ok":true'*) echo "Copia guardada: la verás en el panel, pestaña Versiones."; echo "$HEAD_SHA" > "$MARK" ;;
  *) echo "Aviso: la copia de seguridad NO se ha subido. Respuesta: $RESP" ;;
esac

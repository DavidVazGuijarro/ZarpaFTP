#!/bin/bash
# Crea ZarpaFTP.dmg con fondo que explica, en varios idiomas, que hay que arrastrar la app a Aplicaciones.
# Uso, desde la raíz del repositorio y tras ejecutar ./distribution/build-release.sh:  ./distribution/make-dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# hdiutil avisa de que sus subcomandos están "deprecated" aunque siguen funcionando; se filtra solo ese aviso y se dejan pasar los errores reales.
hdi() { hdiutil "$@" 2> >(grep -v 'is deprecated' >&2); }

APP="build/Build/Products/Release/ZarpaFTP.app"
VOL="ZarpaFTP"
OUT="ZarpaFTP.dmg"
[ -d "$APP" ] || { echo "No encuentro $APP. Compila primero con xcodebuild."; exit 1; }

# Si ya hay un volumen "ZarpaFTP" montado (p. ej. de una prueba anterior), macOS montaría el nuevo como "ZarpaFTP 2"
# y Finder se confundiría de disco. Se expulsan antes.
# (macOS guarda los nombres con otra normalización de Unicode, así que se busca con `mount` en vez de con un glob.)
mount | sed -n 's|^.* on \(/Volumes/.*\) (.*$|\1|p' | grep -i 'ZarpaFTP' | while IFS= read -r v; do
  echo "Expulsando $v"
  hdi detach "$v" >/dev/null 2>&1 || hdi detach "$v" -force >/dev/null 2>&1 || true
done || true

WORK="$(mktemp -d)"
MOUNT=""
cleanup() { [ -n "$MOUNT" ] && hdi detach "$MOUNT" -force >/dev/null 2>&1; rm -rf "$WORK"; }
trap cleanup EXIT
SRC="$WORK/src"
mkdir -p "$SRC/.background"
cp -R "$APP" "$SRC/ZarpaFTP.app"
ln -s /Applications "$SRC/Applications"
# Fondo en alta resolución (Retina) si existe tiffutil; si no, el normal.
if command -v tiffutil >/dev/null 2>&1; then
  tiffutil -cathidpicheck distribution/dmg/background.png distribution/dmg/background@2x.png -out "$SRC/.background/background.tiff" 2>/dev/null
else
  cp distribution/dmg/background.png "$SRC/.background/background.tiff"
fi

RW="$WORK/rw.dmg"
hdi create -srcfolder "$SRC" -volname "$VOL" -fs HFS+ -format UDRW -ov "$RW" >/dev/null
MOUNT="$(hdi attach -readwrite -noverify -noautoopen "$RW" | grep -o '/Volumes/.*' | head -1)"
echo "Montado en $MOUNT"
case "$MOUNT" in
  *" "[0-9]) echo "El volumen se montó como $MOUNT (hay otro volumen ZarpaFTP montado). Expúlsalo y reintenta."; exit 1 ;;
esac

# Carpetas internas fuera de la vista aunque el usuario tenga activado "mostrar archivos ocultos".
rm -rf "$MOUNT/.fseventsd"
command -v SetFile >/dev/null 2>&1 && SetFile -a V "$MOUNT/.background" || true

# Posición de los iconos y fondo (Finder pide permiso de automatización la primera vez).
osascript >/dev/null <<OSA
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 548}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set background picture of opts to file ".background:background.tiff"
    set position of item "ZarpaFTP.app" of container window to {170, 155}
    set position of item "Applications" of container window to {490, 155}
    try
      set position of item ".background" of container window to {1200, 1200}
    end try
    try
      set position of item ".fseventsd" of container window to {1200, 1200}
    end try
    update without registering applications
    delay 2
    close
  end tell
end tell
OSA

sync
hdi detach "$MOUNT" >/dev/null || { sleep 3; hdi detach "$MOUNT" -force >/dev/null; }
MOUNT=""
rm -f "$OUT"
hdi convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT" >/dev/null
echo "Listo: $OUT"

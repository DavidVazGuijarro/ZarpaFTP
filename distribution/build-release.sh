#!/bin/bash
# Compila ZarpaFTP en Release (firma propia si existe, si no ad-hoc; sin cuenta de desarrollador) en build/Build/Products/Release/ZarpaFTP.app
# Uso, desde la raíz del repositorio:  ./distribution/build-release.sh
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf build
IDENTITY="-"
if security find-identity -v -p codesigning | grep -q "ZarpaFTP Local Signing"; then
  IDENTITY="ZarpaFTP Local Signing"
  echo "Firmando con «ZarpaFTP Local Signing» (los permisos de macOS se conservan entre compilaciones)."
else
  echo "Firma ad-hoc: macOS volverá a pedir permisos tras cada compilación. Para evitarlo: ./distribution/crear-firma-local.sh"
fi
xcodebuild -project ZarpaFTP.xcodeproj -scheme ZarpaFTP -configuration Release -derivedDataPath build \
  CODE_SIGN_IDENTITY="$IDENTITY" CODE_SIGNING_REQUIRED=YES DEVELOPMENT_TEAM="" build | tail -n 5
[ -d build/Build/Products/Release/ZarpaFTP.app ] && echo "Compilado: build/Build/Products/Release/ZarpaFTP.app"

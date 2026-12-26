#!/bin/bash
# Compila ZarpaFTP en Release (firma propia si existe, si no ad-hoc; sin cuenta de desarrollador) en build/Build/Products/Release/ZarpaFTP.app
# Uso, desde la raíz del repositorio:  ./distribution/build-release.sh
set -euo pipefail
cd "$(dirname "$0")/.."
# Se borra todo salvo la memoria de la barra de progreso
mkdir -p build && find build -mindepth 1 -maxdepth 1 ! -name .pasos -exec rm -rf {} +
# Siempre se compila con firma ad-hoc (con una identidad real, Xcode exigiría un equipo de desarrollo también para las
# librerías) y después se vuelve a firmar la app con la firma propia, si existe.
SIGN=""
if security find-identity -v -p codesigning | grep -q "ZarpaFTP Local Signing"; then
  SIGN="ZarpaFTP Local Signing"
  echo "Firmando con «ZarpaFTP Local Signing» (los permisos de macOS se conservan entre compilaciones)."
else
  echo "Firma ad-hoc: macOS volverá a pedir permisos tras cada compilación. Para evitarlo: ./distribution/crear-firma-local.sh"
fi
# Versión y compilación opcionales (las pone release.sh): ZARPAFTP_VERSION=1.0.1 ZARPAFTP_BUILD=2
EXTRA=()
[ -n "${ZARPAFTP_VERSION:-}" ] && EXTRA+=("MARKETING_VERSION=$ZARPAFTP_VERSION")
[ -n "${ZARPAFTP_BUILD:-}" ] && EXTRA+=("CURRENT_PROJECT_VERSION=$ZARPAFTP_BUILD")
# Compilación propia (no es la de la tienda): sin prueba ni compra.
EXTRA+=('OTHER_SWIFT_FLAGS=$(inherited) -DLOCAL_BUILD')
./distribution/xcodebuild-barra.sh -project ZarpaFTP.xcodeproj -scheme ZarpaFTP -configuration Release -derivedDataPath build \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=YES DEVELOPMENT_TEAM="" ${EXTRA[@]+"${EXTRA[@]}"} build
APP=build/Build/Products/Release/ZarpaFTP.app
if [ -n "$SIGN" ] && [ -d "$APP" ]; then
  codesign --force --deep --options runtime --timestamp=none --sign "$SIGN" \
    --entitlements ZarpaFTP/Support/ZarpaFTP.entitlements "$APP"
  codesign --verify --deep --strict "$APP" && echo "Firmada con «${SIGN}»."
fi
[ -d build/Build/Products/Release/ZarpaFTP.app ] && echo "Compilado: build/Build/Products/Release/ZarpaFTP.app"

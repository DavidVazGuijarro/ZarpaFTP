#!/bin/bash
# Compila ZarpaFTP en Release (firma ad-hoc, sin cuenta de desarrollador) en build/Build/Products/Release/ZarpaFTP.app
# Uso, desde la raíz del repositorio:  ./distribution/build-release.sh
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf build
xcodebuild -project ZarpaFTP.xcodeproj -scheme ZarpaFTP -configuration Release -derivedDataPath build \
  CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=YES DEVELOPMENT_TEAM="" build | tail -n 5
[ -d build/Build/Products/Release/ZarpaFTP.app ] && echo "Compilado: build/Build/Products/Release/ZarpaFTP.app"

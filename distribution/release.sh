#!/bin/bash
# Actualiza desde GitHub, compila en Release y crea el DMG de una vez.  Uso, desde la raíz del repositorio:  ./distribution/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."
git pull --ff-only
./distribution/build-release.sh
./distribution/make-dmg.sh
open -R "$(ls -d *.dmg | head -1)"

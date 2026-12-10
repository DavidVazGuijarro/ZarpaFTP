#!/bin/bash
# Ejecuta xcodebuild con una barra de progreso. Uso: ./distribution/xcodebuild-barra.sh <argumentos de xcodebuild>
# El registro completo queda en build/xcodebuild.log. La barra se calcula con los pasos de la compilación anterior
# (la primera vez es una estimación). Devuelve el mismo código de salida que xcodebuild.
set -uo pipefail
mkdir -p build
LOG="build/xcodebuild.log"; MEM="build/.pasos"
TOTAL=$(cat "$MEM" 2>/dev/null || echo 250)
case "$TOTAL" in ''|*[!0-9]*) TOTAL=250;; esac
[ "$TOTAL" -lt 20 ] && TOTAL=20
W=32; N=0; LAST=-1; START=$(date +%s)
draw() {
  local pct=$(( N * 100 / TOTAL )); [ "$pct" -gt 99 ] && pct=99
  [ "$1" = "fin" ] && pct=100
  [ "$pct" = "$LAST" ] && return; LAST=$pct
  local f=$(( pct * W / 100 )) bar="" i=0
  while [ $i -lt $W ]; do if [ $i -lt $f ]; then bar="$bar#"; else bar="$bar."; fi; i=$((i+1)); done
  printf '\r  Compilando [%s] %3d%%  %ds ' "$bar" "$pct" $(( $(date +%s) - START )) >&2
}
: > "$LOG"
draw ini
xcodebuild "$@" 2>&1 | while IFS= read -r line; do
  printf '%s\n' "$line" >> "$LOG"
  case "$line" in
    [A-Z]*" "*) case "$line" in "** "*|Build\ *|Command*|User\ defaults*|Prepare*|Resolve*|Computing*|Fetching*|Checking*|Creating*|Resolved*|Writing*|Using*|Linking*|Downloading*) ;; *) N=$((N+1)); draw ini;; esac;;
  esac
  echo "$N" > build/.contador
done
CODE=${PIPESTATUS[0]}
N=$(cat build/.contador 2>/dev/null || echo "$N")
if [ "$CODE" -eq 0 ] && grep -q "BUILD SUCCEEDED" "$LOG"; then
  echo "$N" > "$MEM"; N=$TOTAL; draw fin; printf '\n' >&2
  grep -E "BUILD SUCCEEDED" "$LOG" | tail -1
  exit 0
fi
printf '\n' >&2
echo "La compilación ha fallado. Errores:" >&2
grep -E "error:|BUILD FAILED" "$LOG" | sort -u | head -40 >&2
echo "(registro completo: $PWD/$LOG)" >&2
exit 1

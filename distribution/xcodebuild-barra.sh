#!/bin/bash
# Ejecuta xcodebuild con una barra de progreso. Uso: ./distribution/xcodebuild-barra.sh <argumentos de xcodebuild>
# El registro completo queda en build/xcodebuild.log. La barra se calcula con los pasos de la compilación anterior
# (la primera vez es una estimación y se va corrigiendo sola). Devuelve el mismo código de salida que xcodebuild.
set -uo pipefail
mkdir -p build
LOG="build/xcodebuild.log"; MEM="build/.pasos"; CNT="build/.contador"
TOTAL=$(cat "$MEM" 2>/dev/null || echo 400)
case "$TOTAL" in ''|*[!0-9]*) TOTAL=400;; esac
[ "$TOTAL" -lt 20 ] && TOTAL=20
W=32; START=$(date +%s)
echo 0 > "$CNT"; : > "$LOG"

draw() {  # $1 = pasos hechos, $2 = total estimado, $3 = "fin" para el 100 %
  local n=$1 t=$2 pct f i=0 bar=""
  # si la estimación se queda corta, el total crece para que la barra siga avanzando (sin llegar nunca al 100 %)
  if [ $(( n * 100 )) -ge $(( t * 90 )) ]; then t=$(( n * 100 / 90 + 1 )); fi
  pct=$(( n * 100 / t )); [ "$pct" -gt 95 ] && pct=95
  [ "${3:-}" = "fin" ] && pct=100
  f=$(( pct * W / 100 ))
  while [ $i -lt $W ]; do if [ $i -lt $f ]; then bar="$bar#"; else bar="$bar."; fi; i=$((i+1)); done
  local s=$(( $(date +%s) - START ))
  printf '\r  Compilando [%s] %3d%%  %dm%02ds ' "$bar" "$pct" $(( s / 60 )) $(( s % 60 )) >&2
}

# El reloj y la barra se refrescan cada segundo, lleguen o no líneas nuevas
( while true; do draw "$(cat "$CNT" 2>/dev/null || echo 0)" "$TOTAL"; sleep 1; done ) &
TICK=$!
trap 'kill $TICK 2>/dev/null' EXIT

N=0
xcodebuild "$@" 2>&1 | while IFS= read -r line; do
  printf '%s\n' "$line" >> "$LOG"
  case "$line" in
    [A-Z]*" "*) case "$line" in "** "*|Build\ *|Command*|User\ defaults*|Prepare*|Resolve*|Computing*|Fetching*|Checking*|Creating*|Resolved*|Writing*|Using*|Linking*|Downloading*) ;; *) N=$((N+1)); echo "$N" > "$CNT";; esac;;
  esac
done
CODE=${PIPESTATUS[0]}
kill $TICK 2>/dev/null; wait $TICK 2>/dev/null
N=$(cat "$CNT" 2>/dev/null || echo 0)
if [ "$CODE" -eq 0 ] && grep -q "BUILD SUCCEEDED" "$LOG"; then
  echo "$N" > "$MEM"; draw "$N" "$N" fin; printf '\n' >&2
  grep -E "BUILD SUCCEEDED" "$LOG" | tail -1
  exit 0
fi
printf '\n' >&2
echo "La compilación ha fallado. Errores:" >&2
grep -E "error:|BUILD FAILED" "$LOG" | sort -u | head -40 >&2
echo "(registro completo: $PWD/$LOG)" >&2
exit 1

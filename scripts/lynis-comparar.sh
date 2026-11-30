#!/usr/bin/env bash
# =============================================================================
#  lynis-comparar.sh
#  Compara la última medición "antes" con la última "despues" de reportes/.
#
#  Uso:
#      ./scripts/lynis-comparar.sh                 # usa las últimas de cada etiqueta
#      ./scripts/lynis-comparar.sh A.dat B.dat     # compara dos reportes concretos
#
#  Muestra el puntaje, la cantidad de advertencias y sugerencias, y qué
#  sugerencias de Lynis quedaron resueltas o aparecieron después del hardening.
#  Escribe además un resumen en reportes/comparacion-<fecha>.md
# =============================================================================

set -Eeuo pipefail

RAIZ="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
DIR="${RAIZ}/reportes"

if [[ $# -eq 2 ]]; then
  ANTES="$1"; DESPUES="$2"
else
  ANTES="$(ls -1t "$DIR"/lynis-antes-*.dat 2>/dev/null | head -1 || true)"
  DESPUES="$(ls -1t "$DIR"/lynis-despues-*.dat 2>/dev/null | head -1 || true)"
fi
[[ -f "$ANTES" && -f "$DESPUES" ]] || { echo "Faltan reportes. Ejecutá primero lynis-medir.sh antes y despues."; exit 1; }

# Valor de una clave del reporte (.dat de Lynis: clave=valor)
valor()  { { grep -m1 "^$2=" "$1" || true; } | cut -d= -f2; }
contar() { grep -c "^$2\[\]=" "$1" || true; }
# Identificadores de prueba (ej. SSH-7408) de advertencias o sugerencias
ids()    { grep "^$2\[\]=" "$1" | cut -d= -f2 | cut -d'|' -f1 | sort -u; }

IA="$(valor "$ANTES" hardening_index)";   ID="$(valor "$DESPUES" hardening_index)"
WA="$(contar "$ANTES" warning)";          WD="$(contar "$DESPUES" warning)"
SA="$(contar "$ANTES" suggestion)";       SD="$(contar "$DESPUES" suggestion)"
TA="$(valor "$ANTES" lynis_tests_done)";  TD="$(valor "$DESPUES" lynis_tests_done)"

RESUELTAS="$(comm -23 <(ids "$ANTES" suggestion) <(ids "$DESPUES" suggestion))"
NUEVAS="$(comm -13 <(ids "$ANTES" suggestion) <(ids "$DESPUES" suggestion))"
PENDIENTES="$(grep '^suggestion\[\]=' "$DESPUES" | cut -d= -f2 | awk -F'|' '{printf "| %s | %s |\n", $1, $2}')"

SALIDA="${DIR}/comparacion-$(date +%Y%m%d-%H%M%S).md"
{
  echo "# Comparación Lynis: antes y después del hardening"
  echo
  echo "| | Antes | Después |"
  echo "|---|---|---|"
  echo "| **Hardening index** | **${IA}** | **${ID}** |"
  echo "| Advertencias | ${WA} | ${WD} |"
  echo "| Sugerencias | ${SA} | ${SD} |"
  echo "| Pruebas realizadas | ${TA} | ${TD} |"
  echo
  echo "Reportes: \`$(basename "$ANTES")\` y \`$(basename "$DESPUES")\`"
  echo
  echo "## Sugerencias resueltas"
  if [[ -n "$RESUELTAS" ]]; then printf -- '- %s\n' $RESUELTAS; else echo "- (ninguna)"; fi
  echo
  echo "## Sugerencias nuevas después del hardening"
  if [[ -n "$NUEVAS" ]]; then printf -- '- %s\n' $NUEVAS; else echo "- (ninguna)"; fi
  echo
  echo "## Sugerencias que siguen pendientes"
  echo
  echo "| Prueba | Sugerencia |"
  echo "|---|---|"
  echo "${PENDIENTES:-| — | — |}"
} > "$SALIDA"

cat <<RESUMEN

  Hardening index:  ${IA}  →  ${ID}   (diferencia: $(( ID - IA )))
  Advertencias:     ${WA}  →  ${WD}
  Sugerencias:      ${SA}  →  ${SD}

  Detalle en: ${SALIDA}

RESUMEN

#!/usr/bin/env bash
# =============================================================================
#  lynis-medir.sh
#  Ejecuta una auditoría de Lynis y guarda el resultado en reportes/.
#
#  Uso:
#      sudo ./scripts/lynis-medir.sh antes      # antes del hardening
#      sudo ./scripts/lynis-medir.sh despues    # después del hardening y del reinicio
#
#  Genera, en la carpeta reportes/ del repositorio:
#      lynis-<etiqueta>-<fecha>.txt   salida completa (lo que se ve en pantalla)
#      lynis-<etiqueta>-<fecha>.dat   reporte en formato clave=valor (para comparar)
#  y muestra el "Hardening index" (0 a 100).
# =============================================================================

set -Eeuo pipefail

ETIQUETA="${1:-}"
[[ "$ETIQUETA" =~ ^[a-zA-Z0-9_-]+$ ]] || { echo "Uso: sudo $0 antes|despues"; exit 1; }
[[ $EUID -eq 0 ]] || { echo "Ejecutalo con sudo: sudo $0 $ETIQUETA"; exit 1; }

# Carpeta reportes/ al lado de este script (funciona desde cualquier directorio).
RAIZ="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
DESTINO="${RAIZ}/reportes"
mkdir -p "$DESTINO"
FECHA="$(date +%Y%m%d-%H%M%S)"
BASE="${DESTINO}/lynis-${ETIQUETA}-${FECHA}"

# Lynis desde los repositorios de Debian. Usá la MISMA versión antes y después:
# si cambia la versión, cambian los controles y el puntaje no es comparable.
if ! command -v lynis >/dev/null; then
  echo "Instalando Lynis..."
  apt-get update -q && apt-get -y -q install lynis
fi
echo "Lynis $(lynis show version) – auditoría '${ETIQUETA}' (tarda 1 o 2 minutos)..."

# --quick: no se detiene a pedir Enter entre secciones. Lynis devuelve código
# distinto de 0 cuando encuentra advertencias, por eso el "|| true".
lynis audit system --quick --no-colors > "${BASE}.txt" 2>&1 || true
cp /var/log/lynis-report.dat "${BASE}.dat"

# Los archivos quedan a nombre de quien ejecutó sudo, para poder subirlos o borrarlos.
if [[ -n "${SUDO_USER:-}" ]]; then chown "$SUDO_USER:" "${BASE}.txt" "${BASE}.dat"; fi

INDICE="$({ grep -m1 '^hardening_index=' "${BASE}.dat" || true; } | cut -d= -f2)"
ADVERTENCIAS="$(grep -c '^warning\[\]=' "${BASE}.dat" || true)"
SUGERENCIAS="$(grep -c '^suggestion\[\]=' "${BASE}.dat" || true)"

cat <<RESULTADO

  Hardening index ...... ${INDICE} / 100
  Advertencias ......... ${ADVERTENCIAS}
  Sugerencias .......... ${SUGERENCIAS}

  Guardado en:
    ${BASE}.txt
    ${BASE}.dat

RESULTADO

#!/bin/bash
# Runner unificado KP-24 (Odoo 19.0+e - Odoo.sh)
#
# Modos de uso:
#   MODE=diag bash ~/tmp/kp24_unificado/run_all.sh
#       -> Solo corre 01_diagnostico_prod.py (100% solo lectura).
#
#   DRY_RUN=1 bash ~/tmp/kp24_unificado/run_all.sh   (por defecto!)
#       -> Corre 01 (solo lectura) y luego 02 -> 03 -> 04 -> 05 -> 06
#          EN UNA SOLA SESIÓN con rollback final (simulación end-to-end real).
#
#   DRY_RUN=0 bash ~/tmp/kp24_unificado/run_all.sh
#       -> Corre 01 -> 02 -> 03 -> 04 -> 05 -> 06 paso a paso PERSISTIENDO cambios (COMMIT).
#
# Variables opcionales:
#   DB=otra_base | PL_USD_ID=4 | PL_ARS_UNIDAD_ID=1 | COMPANY_NAME="..."
#   ALLOW_STOCK_REVAL=1 | INCLUDE_ZERO_COST=1 | CREATE_MISSING_CATEGS=0
#   CREATE_BULTO_UOM=0 | REACTIVATE_ARCHIVED=1
set -u
BASE="$(cd "$(dirname "$0")" && pwd)"
TASK="$(basename "$BASE")"
TS="$(date +%Y%m%d_%H%M%S)"
MODE="${MODE:-full}"
DRY_RUN="${DRY_RUN:-1}"

if [ "$MODE" = "diag" ]; then
  MODE_TAG="diag"
elif [ "$DRY_RUN" = "0" ] || [ "$DRY_RUN" = "false" ] || [ "$DRY_RUN" = "no" ]; then
  MODE_TAG="commit"
else
  MODE_TAG="dryrun"
fi

NAME="resultados_${MODE_TAG}_${TS}"
OUT="$BASE/$NAME"
mkdir -p "$OUT"

DB="${DB:-${PGDATABASE:-}}"
DB_ARG=""
if [ -n "$DB" ]; then DB_ARG="-d $DB"; fi

echo "======================================================================"
echo " KP-24 UNIFICADO | MODE=${MODE} | DRY_RUN=${DRY_RUN} (${MODE_TAG}) | DB=${DB:-<odoo.conf>}"
echo "======================================================================"

# 00 - Entorno
{
  echo "Fecha: $(date)"
  echo "Host: $(hostname)"
  echo "DB: ${DB:-<odoo.conf>}"
  echo "MODE: ${MODE} | DRY_RUN: ${DRY_RUN}"
  echo; echo "### odoo-bin --version"; odoo-bin --version 2>&1
  for repo in "$HOME/src/odoo" "$HOME/src/enterprise" "$HOME/src/user"; do
    [ -d "$repo/.git" ] && { echo; echo "### git $repo"; git -C "$repo" log -5 --oneline 2>&1; }
  done
  echo; echo "### src/user"; ls -la "$HOME/src/user" 2>&1
} > "$OUT/00_entorno.txt" 2>&1

export KP24_BASE_DIR="$BASE"
export DRY_RUN
export PL_USD_ID="${PL_USD_ID:-0}"
export PL_ARS_UNIDAD_ID="${PL_ARS_UNIDAD_ID:-0}"
export COMPANY_NAME="${COMPANY_NAME:-}"
export ALLOW_STOCK_REVAL="${ALLOW_STOCK_REVAL:-0}"
export INCLUDE_ZERO_COST="${INCLUDE_ZERO_COST:-0}"
export CREATE_MISSING_CATEGS="${CREATE_MISSING_CATEGS:-1}"
export CREATE_MISSING_SUPPLIERS="${CREATE_MISSING_SUPPLIERS:-1}"
export CREATE_BULTO_UOM="${CREATE_BULTO_UOM:-1}"
export REACTIVATE_ARCHIVED="${REACTIVATE_ARCHIVED:-0}"
export SKIP_CODES="${SKIP_CODES:-}"

# 01 - Diagnóstico (siempre solo lectura)
echo ">> Ejecutando 01_diagnostico_prod ..."
echo "exec(open('$BASE/scripts/_lib.py', encoding='utf-8').read()); exec(open('$BASE/scripts/01_diagnostico_prod.py', encoding='utf-8').read())" \
  | odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/01_diagnostico_prod.txt" 2>&1

if [ "$MODE" = "diag" ]; then
  echo ">> MODE=diag: omitiendo scripts 02..06."
elif [ "$MODE_TAG" = "dryrun" ]; then
  # Simulación end-to-end en UNA sola sesión compartida (rollback final garantizado)
  echo ">> Ejecutando simulación end-to-end 02 -> 03 -> 04 -> 05 -> 06 (SHARED_TX=1, rollback final) ..."
  {
    echo "exec(open('$BASE/scripts/_lib.py', encoding='utf-8').read())"
    for s in 02_cargar_productos_nuevos.py 03_costos_y_lista_usd.py 04_listas_ars_unificadas_kp24.py 05_pos_contactos_y_archivar_desglose.py 06_verificacion_integral.py; do
      echo "exec(open('$BASE/scripts/$s', encoding='utf-8').read())"
    done
    echo "env.cr.rollback()"
    echo "print('\n[RUNNER] ROLLBACK FINAL EJECUTADO (DRY_RUN=1). Ningún dato fue modificado.')"
  } | SHARED_TX=1 odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/02_06_simulacion_end_to_end.txt" 2>&1
else
  # Ejecución persistente paso a paso (cada script valida y commitea su fase)
  for s in 02_cargar_productos_nuevos.py 03_costos_y_lista_usd.py 04_listas_ars_unificadas_kp24.py 05_pos_contactos_y_archivar_desglose.py 06_verificacion_integral.py; do
    n="$(basename "$s" .py)"
    echo ">> Ejecutando $n (DRY_RUN=0, COMMIT) ..."
    echo "exec(open('$BASE/scripts/_lib.py', encoding='utf-8').read()); exec(open('$BASE/scripts/$s', encoding='utf-8').read())" \
      | SHARED_TX=0 odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/$n.txt" 2>&1
    if grep -q "Traceback\|\[ERROR CRÍTICO\]" "$OUT/$n.txt" 2>/dev/null; then
      echo "!! DETENIDO en $n por error detectado. Revisar $OUT/$n.txt"
      break
    fi
  done
fi

# Empaquetar zip con python3
python3 -c "import shutil,sys; print(shutil.make_archive(sys.argv[1], 'zip', sys.argv[2], sys.argv[3]))" \
  "$BASE/${TASK}_${MODE_TAG}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos en $OUT:"
ls -la "$OUT"
echo "Con errores:"
grep -l "Traceback\|!! ERROR\|\[ERROR CRÍTICO\]" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${MODE_TAG}_${TS}.zip  (descargar desde pestaña Editor)"

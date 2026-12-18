#!/bin/bash
# Ejecuta todos los scripts scripts/[0-9]*.py con odoo-bin shell y arma un zip con .txt y .csv.
# Uso:  bash ~/tmp/dim38_produccion/run_all.sh                 (DRY_RUN=1 por defecto)
#       DRY_RUN=0 bash ~/tmp/dim38_produccion/run_all.sh       (importación real con commit)
set -u
BASE="$(cd "$(dirname "$0")" && pwd)"
export TASK_DIR="$BASE"
TASK="$(basename "$BASE")"
TS="$(date +%Y%m%d_%H%M%S)"
NAME="resultados_${TS}"
OUT="$BASE/$NAME"
mkdir -p "$OUT"

DB="${DB:-${PGDATABASE:-}}"
DB_ARG=""
if [ -n "$DB" ]; then DB_ARG="-d $DB"; fi

{
  echo "Fecha: $(date)"
  echo "Host: $(hostname)"
  echo "DB: ${DB:-<odoo.conf>}"
  echo "DRY_RUN: ${DRY_RUN:-1}"
  echo; echo "### odoo-bin --version"; odoo-bin --version 2>&1
} > "$OUT/00_entorno.txt" 2>&1

for f in "$BASE"/scripts/[0-9]*.py; do
  [ -f "$f" ] || continue
  n="$(basename "$f" .py)"
  echo ">> Ejecutando $n ..."
  echo "exec(open('$BASE/scripts/_lib.py').read()); exec(open('$f').read())" \
    | odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/$n.txt" 2>&1
done

mv "$BASE"/plan_produccion_*.csv "$OUT"/ 2>/dev/null || true
mv "$BASE"/resultado_produccion_*.csv "$OUT"/ 2>/dev/null || true

python3 -c "import shutil,sys; print(shutil.make_archive(sys.argv[1], 'zip', sys.argv[2], sys.argv[3]))" \
  "$BASE/${TASK}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos:"; ls -la "$OUT"
echo "Con errores:"; grep -l "Traceback\|!! ERROR" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${TS}.zip  (descargar desde pestaña Editor)"

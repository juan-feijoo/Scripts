#!/bin/bash
# ==============================================================================
# AL-9 - Carga unificada de categorias y productos para ALDEBARAN ARGENTINA S.A.
# ==============================================================================
# COMANDOS PARA EJECUTAR EN ODOO.SH (STAGING / PRODUCCION):
#
# 0) Verificar build ([production/19.0] o [staging/19.0]) y base:
#    whoami; hostname; echo $HOME; echo "PGDATABASE=$PGDATABASE"
#    odoo-bin --version
#    psql -lqt | cut -d'|' -f1 | grep -v '^\s*$'
#
# 1) Pegar el contenido completo de instalar_en_sh.sh en el Shell de Odoo.sh
#
# 2) Normalizar saltos de linea, permisos y verificar MD5:
#    cd ~/tmp/al9_productos && sed -i 's/\r$//' run_all.sh scripts/_lib.py scripts/01_cargar_productos_aldebaran.py && chmod +x run_all.sh && md5sum run_all.sh scripts/_lib.py scripts/01_cargar_productos_aldebaran.py
#
# 3) Prueba de humo:
#    echo "print(env['res.company'].search([]).mapped('name'))" | odoo-bin shell -d $PGDATABASE --no-http --log-level=warn
#
# 4) Correr en MODO DRY-RUN (por defecto, NO guarda cambios, hace rollback):
#    cd ~/tmp/al9_productos && bash run_all.sh
#
# 5) Revisar errores y resumen del DRY-RUN:
#    grep -l "Traceback\|!! ERROR" ~/tmp/al9_productos/resultados_*/*.txt
#    tail -n 80 ~/tmp/al9_productos/resultados_*/01_cargar_productos_aldebaran.txt
#
# 6) Aplicar realmente en BD (CON COMMIT, solo despues de validar el DRY-RUN):
#    cd ~/tmp/al9_productos && DRY_RUN=0 bash run_all.sh
#    (o especificando otra base: DB=nombre_base DRY_RUN=0 bash run_all.sh)
#
# 7) Descargar resultados desde pestana Editor:
#    tmp/al9_productos/al9_productos_AAAAMMDD_HHMMSS.zip -> clic derecho -> Download
#
# 8) Limpieza opcional al finalizar todo:
#    rm -rf ~/tmp/al9_productos
# ==============================================================================
set -u
BASE="$(cd "$(dirname "$0")" && pwd)"
TASK="$(basename "$BASE")"
TS="$(date +%Y%m%d_%H%M%S)"
NAME="resultados_${TS}"
OUT="$BASE/$NAME"
mkdir -p "$OUT"

DB="${DB:-${PGDATABASE:-}}"
DB_ARG=""
if [ -n "$DB" ]; then DB_ARG="-d $DB"; fi

DRY_RUN="${DRY_RUN:-1}"
export DRY_RUN
echo ">> Modo de ejecucion: DRY_RUN=$DRY_RUN (1=simulacion/rollback, 0=commit real)"

# 00 - Entorno
{
  echo "Fecha: $(date)"
  echo "Host: $(hostname)"
  echo "DB: ${DB:-<odoo.conf>}"
  echo "DRY_RUN: $DRY_RUN"
  echo; echo "### odoo-bin --version"; odoo-bin --version 2>&1
  for repo in "$HOME/src/odoo" "$HOME/src/enterprise" "$HOME/src/user"; do
    [ -d "$repo/.git" ] && { echo; echo "### git $repo"; git -C "$repo" log -5 --oneline 2>&1; }
  done
  echo; echo "### src/user"; ls -la "$HOME/src/user" 2>&1
} > "$OUT/00_entorno.txt" 2>&1

# NN - Scripts Python dentro de odoo-bin shell
for f in "$BASE"/scripts/[0-9]*.py; do
  [ -f "$f" ] || continue
  n="$(basename "$f" .py)"
  echo ">> Ejecutando $n (DRY_RUN=$DRY_RUN) ..."
  echo "exec(open('$BASE/scripts/_lib.py').read()); exec(open('$f').read())" \
    | odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/$n.txt" 2>&1
done

# 99 - Logs filtrados (opcional)
if [ -n "${LOG_PATTERN:-}" ]; then
  echo ">> Filtrando logs con /$LOG_PATTERN/ ..."
  {
    echo "### ls $HOME/logs"; ls -la "$HOME/logs" 2>&1
    for lf in "$HOME"/logs/odoo.log*; do
      [ -f "$lf" ] || continue
      echo; echo "########## $lf"
      case "$lf" in
        *.gz) zgrep -iE "$LOG_PATTERN" "$lf" | tail -n 3000 ;;
        *)    grep  -iE "$LOG_PATTERN" "$lf" | tail -n 3000 ;;
      esac
    done
  } > "$OUT/99_logs_odoo.txt" 2>&1
fi

# Zip con python (no depende del binario zip)
python3 -c "import shutil,sys; print(shutil.make_archive(sys.argv[1], 'zip', sys.argv[2], sys.argv[3]))" \
  "$BASE/${TASK}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos:"; ls -la "$OUT"
echo "Con errores:"; grep -l "Traceback\|!! ERROR" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${TS}.zip  (descargar desde pestaña Editor)"

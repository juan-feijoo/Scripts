#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/dim38_stock_lotes
mkdir -p ~/tmp/dim38_stock_lotes/scripts && cd ~/tmp/dim38_stock_lotes
cat > ~/tmp/dim38_stock_lotes/run_all.sh <<'__EOF_AUDIT__'
#!/bin/bash
# Ejecuta todos los scripts scripts/[0-9]*.py con odoo-bin shell y arma un zip con .txt y .csv.
# Uso:  bash ~/tmp/dim38_stock_lotes/run_all.sh                 (DRY_RUN=1 por defecto)
#       DRY_RUN=0 bash ~/tmp/dim38_stock_lotes/run_all.sh       (importación real con commit)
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

mv "$BASE"/auditoria_lotes_*.csv "$OUT"/ 2>/dev/null || true
mv "$BASE"/resultado_lotes_*.csv "$OUT"/ 2>/dev/null || true

python3 -c "import shutil,sys; print(shutil.make_archive(sys.argv[1], 'zip', sys.argv[2], sys.argv[3]))" \
  "$BASE/${TASK}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos:"; ls -la "$OUT"
echo "Con errores:"; grep -l "Traceback\|!! ERROR" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${TS}.zip  (descargar desde pestaña Editor)"
__EOF_AUDIT__
cat > ~/tmp/dim38_stock_lotes/scripts/_lib.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Helpers compartidos para auditoría e importación de stock por lote/partida (Por partida).
import csv
import json
import os
import traceback
from collections import Counter


def _parse_bool_env(name, default=False):
    val = os.environ.get(name)
    if val is None or val == '':
        return default
    return val.strip().lower() not in ('0', 'false', 'no', 'n', 'off')


def _resolve_task_dir():
    for candidate in (
        os.environ.get('TASK_DIR', ''),
        os.getcwd(),
        os.path.expanduser('~/tmp/dim38_stock_lotes'),
    ):
        if candidate and os.path.isdir(os.path.join(candidate, 'scripts')):
            return candidate
    return os.path.expanduser('~/tmp/dim38_stock_lotes')


TASK_DIR = _resolve_task_dir()

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA (editables acá o vía variables de entorno)
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', '')
LOCATION_ID = os.environ.get('LOCATION_ID', '')
LOCATION_NAME = os.environ.get('LOCATION_NAME', '')
DRY_RUN = _parse_bool_env('DRY_RUN', True)
SKIP_NO_TRACKING = _parse_bool_env('SKIP_NO_TRACKING', True)  # Si Odoo tiene tracking='none', omitir sin error
SKIP_DECIMALS = _parse_bool_env('SKIP_DECIMALS', True)
SKIP_DOT_LOT = _parse_bool_env('SKIP_DOT_LOT', True)  # Partida '.' o vacía
SKIP_ZERO = _parse_bool_env('SKIP_ZERO', True)
SKIP_NEGATIVES = True
SET_LOT_REF = _parse_bool_env('SET_LOT_REF', True)  # Guardar Número de despacho en stock.lot.ref
UPDATE_EXISTING_LOT_EXP = _parse_bool_env('UPDATE_EXISTING_LOT_EXP', False)
ALLOW_PARTIAL = _parse_bool_env('ALLOW_PARTIAL', False)
ACCOUNTING_DATE = os.environ.get('ACCOUNTING_DATE', '').strip()
INVENTORY_NAME = os.environ.get('INVENTORY_NAME', 'Carga Stock Inicial Lotes DIMAT')


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def has_field(model, fname):
    return fname in env[model]._fields


def safe(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None


def get_company(name=None):
    name = name or COMPANY_NAME
    companies = env['res.company'].search([('name', 'ilike', name)]) if name else env['res.company'].search([], order='id')
    if not companies:
        print('!! No se encontró compañía ilike %r' % name)
        return env['res.company']
    if len(companies) > 1:
        print('!! Varias compañías encontradas (%s), uso la primera: %s (id=%s)' % (
            len(companies), companies[0].name, companies[0].id))
    return companies[0]


def is_product_storable(tmpl):
    if has_field('product.template', 'is_storable'):
        return bool(tmpl.is_storable)
    return tmpl.type == 'product'


def resolve_target_location(company):
    Loc = env['stock.location']
    if LOCATION_ID:
        loc = Loc.browse(int(LOCATION_ID)).exists()
        if not loc or loc.usage != 'internal':
            print('!! LOCATION_ID=%s no existe o no es ubicación interna' % LOCATION_ID)
            return None
        return loc

    if LOCATION_NAME:
        locs = Loc.search([
            ('usage', '=', 'internal'),
            ('company_id', 'in', [company.id, False]),
            '|', ('complete_name', '=', LOCATION_NAME), ('complete_name', 'ilike', LOCATION_NAME),
        ], order='id')
        exact = locs.filtered(lambda l: l.complete_name == LOCATION_NAME)
        if len(exact) == 1:
            return exact[0]
        if len(locs) == 1:
            return locs[0]
        print('!! LOCATION_NAME=%r ambiguo/no encontrado: %s' % (
            LOCATION_NAME, [(l.id, l.complete_name) for l in locs]))
        return None

    whs = env['stock.warehouse'].search([('company_id', '=', company.id)], order='id')
    if len(whs) == 1 and whs[0].lot_stock_id:
        return whs[0].lot_stock_id

    print('!! Hay %s almacenes; especificá LOCATION_ID o LOCATION_NAME' % len(whs))
    return None


def load_lot_rows():
    lot_file = os.environ.get('LOT_FILE', '').strip()
    chosen = lot_file or os.path.join(TASK_DIR, 'lotes_stock.json')
    with open(chosen, 'r', encoding='utf-8') as f:
        data = json.load(f)
    return data['records'], {
        'source_file': data.get('source_file', os.path.basename(chosen)),
        'headers': data.get('headers', []),
    }


def to_exp_datetime_str(venc_iso):
    """Convierte YYYY-MM-DD a YYYY-MM-DD 12:00:00 (mediodía UTC) para evitar corrimiento -1 día en UTC-3."""
    if not venc_iso:
        return False
    s = str(venc_iso).strip()[:10]
    if len(s) == 10 and s[4] == '-' and s[7] == '-':
        return s + ' 12:00:00'
    return False


def build_product_and_lot_index(company, loc=None):
    Product = env['product.product'].with_context(active_test=False)
    all_prods = Product.search([])
    active_by_code = {}
    archived_by_code = {}
    lower_active = {}
    for p in all_prods:
        code = (p.default_code or '').strip()
        if not code:
            continue
        target = active_by_code if p.active else archived_by_code
        target.setdefault(code, []).append(p)
        if p.active:
            lower_active.setdefault(code.lower(), []).append(p)

    Lot = env['stock.lot']
    lots_by_key = {}
    for lot in Lot.search([('company_id', 'in', [company.id, False])]):
        lots_by_key[(lot.product_id.id, (lot.name or '').strip())] = lot

    quant_by_prod_lot = {}
    reserved_by_prod_lot = {}
    if loc:
        for q in env['stock.quant'].search([('location_id', '=', loc.id)]):
            if q.package_id or q.owner_id:
                continue
            key = (q.product_id.id, q.lot_id.id if q.lot_id else False)
            quant_by_prod_lot[key] = quant_by_prod_lot.get(key, 0.0) + q.quantity
            if q.reserved_quantity:
                reserved_by_prod_lot[key] = reserved_by_prod_lot.get(key, 0.0) + q.reserved_quantity

    return {
        'active_by_code': active_by_code,
        'archived_by_code': archived_by_code,
        'lower_active': lower_active,
        'lots_by_key': lots_by_key,
        'quant_by_prod_lot': quant_by_prod_lot,
        'reserved_by_prod_lot': reserved_by_prod_lot,
    }


def classify_lot_rows(rows, idx, loc=None):
    dup_file_counts = Counter((r['cod_articu'], r['partida']) for r in rows)
    has_exp_field = has_field('stock.lot', 'expiration_date')
    has_use_exp = has_field('product.template', 'use_expiration_date')

    results = []
    for r in rows:
        code = r['cod_articu']
        part = r['partida']
        saldo = float(r['saldo'])
        base = {
            'row': r['row'],
            'cod_articu': code,
            'descrip': r['descrip'],
            'partida': part,
            'despacho': r['despacho'],
            'vencimiento': r['vencimiento'] or '',
            'saldo': saldo,
            'product': None,
            'lot': None,
            'current_qty': None,
            'reserved_qty': 0.0,
            'note': '',
        }

        if dup_file_counts[(code, part)] > 1:
            base['status'] = 'DUP_IN_FILE'
            base['note'] = 'Par (código, partida) repetido %s veces en archivo' % dup_file_counts[(code, part)]
            results.append(base)
            continue

        active_matches = idx['active_by_code'].get(code, [])
        if len(active_matches) > 1:
            base['status'] = 'DUP_IN_ODOO'
            base['note'] = 'IDs en Odoo: %s' % [p.id for p in active_matches]
            results.append(base)
            continue

        if not active_matches:
            arch = idx['archived_by_code'].get(code, [])
            if arch:
                base['status'] = 'ARCHIVED'
                base['product'] = arch[0]
                base['note'] = 'Producto archivado id=%s' % [p.id for p in arch]
                results.append(base)
                continue
            ci = idx['lower_active'].get(code.lower(), [])
            base['status'] = 'NOT_FOUND'
            if ci:
                base['note'] = 'Solo case-insensitive: %s' % [(p.id, p.default_code) for p in ci]
            results.append(base)
            continue

        prod = active_matches[0]
        base['product'] = prod

        if saldo < 0 and SKIP_NEGATIVES:
            base['status'] = 'SKIP_NEGATIVE'
            base['note'] = 'Saldo negativo'
            results.append(base)
            continue

        if saldo == 0 and SKIP_ZERO:
            base['status'] = 'SKIP_ZERO'
            results.append(base)
            continue

        if not is_product_storable(prod.product_tmpl_id):
            base['status'] = 'NOT_STORABLE'
            base['note'] = 'No almacenable en Odoo'
            results.append(base)
            continue

        if prod.tracking == 'none':
            if SKIP_NO_TRACKING:
                base['status'] = 'SKIP_NO_TRACKING'
                base['note'] = 'En Odoo tracking=none (va por Saldos sin lote)'
                results.append(base)
                continue

        if prod.tracking == 'serial' and abs(saldo - 1.0) > 1e-6:
            base['status'] = 'SERIAL_QTY_GT_1'
            base['note'] = 'tracking=serial pero saldo=%s (debe ser 1 por serie)' % saldo
            results.append(base)
            continue

        if not saldo.is_integer() and SKIP_DECIMALS:
            base['status'] = 'SKIP_DECIMAL'
            base['note'] = 'Cantidad fraccionaria (%s), UdM=%s' % (saldo, prod.uom_id.name)
            results.append(base)
            continue

        if part in ('', '.') and SKIP_DOT_LOT:
            base['status'] = 'SKIP_DOT_LOT'
            base['note'] = 'Partida vacía o "." en archivo'
            results.append(base)
            continue

        existing_lot = idx['lots_by_key'].get((prod.id, part))
        base['lot'] = existing_lot
        if loc:
            key = (prod.id, existing_lot.id if existing_lot else -1)
            base['current_qty'] = idx['quant_by_prod_lot'].get(key, 0.0) if existing_lot else 0.0
            base['reserved_qty'] = idx['reserved_by_prod_lot'].get(key, 0.0) if existing_lot else 0.0

        notes = []
        if r['cod_articu_raw'] != code:
            notes.append('espacio normalizado')
        if existing_lot:
            notes.append('lote existente id=%s' % existing_lot.id)
        if has_exp_field and has_use_exp and prod.product_tmpl_id.use_expiration_date and not r['vencimiento']:
            notes.append('AVISO: use_expiration_date=True pero sin vencimiento en Excel')
        if base['reserved_qty']:
            notes.append('reservado=%s' % base['reserved_qty'])

        base['status'] = 'IMPORT_OK'
        base['note'] = '; '.join(notes)
        results.append(base)

    return results


def write_lot_csv(filename, items):
    path = os.path.join(TASK_DIR, filename)
    fields = ['row', 'status', 'cod_articu', 'descrip', 'partida', 'despacho', 'vencimiento',
              'saldo', 'odoo_product_id', 'odoo_tracking', 'odoo_lot_id', 'current_qty', 'reserved_qty', 'note']
    with open(path, 'w', encoding='utf-8-sig', newline='') as f:
        w = csv.DictWriter(f, fieldnames=fields, delimiter=';')
        w.writeheader()
        for it in items:
            p = it.get('product')
            lot = it.get('lot')
            w.writerow({
                'row': it['row'],
                'status': it['status'],
                'cod_articu': it['cod_articu'],
                'descrip': it['descrip'],
                'partida': it['partida'],
                'despacho': it['despacho'],
                'vencimiento': it['vencimiento'],
                'saldo': it['saldo'],
                'odoo_product_id': p.id if p else '',
                'odoo_tracking': p.tracking if p else '',
                'odoo_lot_id': lot.id if lot else '',
                'current_qty': it['current_qty'] if it['current_qty'] is not None else '',
                'reserved_qty': it['reserved_qty'],
                'note': it['note'],
            })
    return path
__EOF_AUDIT__
cat > ~/tmp/dim38_stock_lotes/scripts/00_cargar_dataset.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 00 - Desempaqueta lotes_stock.json (siempre actualiza salvo KEEP_EXISTING_JSON=1)
import base64
import os
import zlib

h('00 - DATASET DE STOCK POR PARTIDA / LOTE')

EMBEDDED_ZLIB_B64 = (
    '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'
)

target_json = os.path.join(TASK_DIR, 'lotes_stock.json')
keep_existing = os.environ.get('KEEP_EXISTING_JSON', '0') == '1'

if not keep_existing or not os.path.exists(target_json):
    raw = zlib.decompress(base64.b64decode(EMBEDDED_ZLIB_B64))
    with open(target_json, 'wb') as f:
        f.write(raw)
    print('Escrito dataset embebido en:', target_json)
else:
    print('Conservando archivo existente en disco:', target_json)

rows, meta = load_lot_rows()
print('Archivo origen    :', meta.get('source_file'))
print('Total filas       :', len(rows))
print('SKUs únicos       :', len(set(r['cod_articu'] for r in rows)))
print('Positivos (>0)    :', sum(1 for r in rows if r['saldo'] > 0))
print('Decimales (>0)    :', sum(1 for r in rows if r['saldo'] > 0 and not float(r['saldo']).is_integer()))
print('Partida vacía / . :', sum(1 for r in rows if r['partida'] in ('', '.')))
print('Sin vencimiento   :', sum(1 for r in rows if not r['vencimiento']))
__EOF_AUDIT__
cat > ~/tmp/dim38_stock_lotes/scripts/01_auditoria_entorno_lotes.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Auditoría de entorno de lotes/vencimientos (solo lectura)
import odoo

h('01 - AUDITORÍA DE ENTORNO LOTES / VENCIMIENTOS')
print('Odoo release:', odoo.release.version)
print('DB name     :', env.cr.dbname)

company = get_company()
loc = resolve_target_location(company)
print('Compañía    :', '%s (id=%s)' % (company.name, company.id))
print('Ubicación   :', ('%s (id=%s)' % (loc.complete_name, loc.id)) if loc else 'NO RESUELTA')

sub('Soporte de vencimientos (product_expiry)')
exp_mod = env['ir.module.module'].search([('name', '=', 'product_expiry')], limit=1)
print('  Módulo product_expiry state :', exp_mod.state if exp_mod else 'no encontrado')
print('  stock.lot.expiration_date   :', has_field('stock.lot', 'expiration_date'))
print('  product.template.use_exp    :', has_field('product.template', 'use_expiration_date'))
print('  stock.lot.ref               :', has_field('stock.lot', 'ref'))

sub('Lotes y quants con lote existentes en Odoo')
print('  Total stock.lot             :', env['stock.lot'].search_count([('company_id', 'in', [company.id, False])]))
if loc:
    q_lot = env['stock.quant'].search([('location_id', '=', loc.id), ('lot_id', '!=', False)])
    print('  Quants con lote en %s : %s (sum_qty=%.2f)' % (loc.complete_name, len(q_lot), sum(q_lot.mapped('quantity'))))
__EOF_AUDIT__
cat > ~/tmp/dim38_stock_lotes/scripts/02_auditoria_cruce_lotes.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Auditoría de cruce de Por partida (4).xlsx contra Odoo (solo lectura)
from collections import Counter
from datetime import datetime

company = get_company()
h('02 - AUDITORÍA DE CRUCE POR PARTIDA vs ODOO (%s)' % company.name)

rows, meta = load_lot_rows()
loc = resolve_target_location(company)
print('Archivo fuente   :', meta.get('source_file'))
print('Ubicación        :', ('%s (id=%s)' % (loc.complete_name, loc.id)) if loc else 'NO RESUELTA')
print('Reglas activas   : SKIP_NO_TRACKING=%s | SKIP_DECIMALS=%s | SKIP_DOT_LOT=%s' % (
    SKIP_NO_TRACKING, SKIP_DECIMALS, SKIP_DOT_LOT))

idx = build_product_and_lot_index(company, loc=loc)
items = classify_lot_rows(rows, idx, loc=loc)

counts = Counter(it['status'] for it in items)
sub('Resumen de clasificación (%s filas)' % len(items))
for st in ('IMPORT_OK', 'SKIP_NO_TRACKING', 'SKIP_DECIMAL', 'SKIP_DOT_LOT', 'SERIAL_QTY_GT_1',
           'NOT_FOUND', 'ARCHIVED', 'NOT_STORABLE', 'DUP_IN_ODOO', 'DUP_IN_FILE', 'SKIP_ZERO', 'SKIP_NEGATIVE'):
    if counts.get(st, 0) or st in ('IMPORT_OK', 'SKIP_NO_TRACKING', 'SKIP_DECIMAL', 'NOT_FOUND', 'ARCHIVED'):
        print('  %-20s : %s' % (st, counts.get(st, 0)))

ok_items = [it for it in items if it['status'] == 'IMPORT_OK']
print('\n  Total unidades a cargar (IMPORT_OK): %.4f' % sum(it['saldo'] for it in ok_items))
print('  SKUs únicos en IMPORT_OK           : %s' % len(set(it['cod_articu'] for it in ok_items)))


def _print_group(title, statuses, limit=300):
    grp = [it for it in items if it['status'] in statuses]
    sub('%s (%s casos)' % (title, len(grp)))
    for it in grp[:limit]:
        p = it.get('product')
        p_txt = ('id=%s trk=%s' % (p.id, p.tracking)) if p else '-'
        print('  fila=%-4s cod=%-18r part=%-14r venc=%-10s qty=%-8s | %s | %s' % (
            it['row'], it['cod_articu'], it['partida'], it['vencimiento'] or '-',
            it['saldo'], p_txt, it['note']))
    if len(grp) > limit:
        print('  ... (%s más, ver CSV)' % (len(grp) - limit))


_print_group('Omitidos porque en Odoo tracking=none (van en Saldos sin lote)', ['SKIP_NO_TRACKING'], limit=200)
_print_group('Excluidos por Decimales (SKIP_DECIMAL)', ['SKIP_DECIMAL'], limit=100)
_print_group('Excluidos por Partida "." o vacía (SKIP_DOT_LOT)', ['SKIP_DOT_LOT'], limit=100)
_print_group('Error Serie con qty != 1 (SERIAL_QTY_GT_1)', ['SERIAL_QTY_GT_1'], limit=100)
_print_group('No encontrados en Odoo (NOT_FOUND)', ['NOT_FOUND'], limit=500)
_print_group('Archivados en Odoo (ARCHIVED)', ['ARCHIVED'], limit=500)
_print_group('No almacenables / Duplicados', ['NOT_STORABLE', 'DUP_IN_ODOO', 'DUP_IN_FILE'], limit=100)

alerts = [it for it in ok_items if it['note']]
sub('IMPORT_OK con alertas / notas (%s casos)' % len(alerts))
for it in alerts[:100]:
    print('  fila=%-4s cod=%-18r part=%-14r venc=%-10s qty=%-8s | %s' % (
        it['row'], it['cod_articu'], it['partida'], it['vencimiento'] or '-', it['saldo'], it['note']))

sub('Muestra primeros 25 IMPORT_OK')
for it in ok_items[:25]:
    print('  fila=%-4s cod=%-18r part=%-14r venc=%-10s cur=%-6s -> new=%-8s' % (
        it['row'], it['cod_articu'], it['partida'], it['vencimiento'] or '-',
        it['current_qty'], it['saldo']))

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
csv_path = write_lot_csv('auditoria_lotes_%s.csv' % ts, items)
print('\nCSV completo guardado en:', csv_path)
__EOF_AUDIT__
cat > ~/tmp/dim38_stock_lotes/scripts/03_importar_lotes.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 03 - Importación de Stock por Lote/Partida vía stock.lot + stock.quant.action_apply_inventory()
# Por defecto DRY_RUN=True (simula todo en transacción real y ejecuta ROLLBACK).
# Para grabar en BD: DRY_RUN=0 odoo-bin shell ... (o DRY_RUN=0 bash run_all.sh)
from collections import Counter
from datetime import datetime

company = get_company()
h('03 - IMPORTACIÓN DE STOCK POR LOTES (%s) | DRY_RUN=%s' % (company.name, DRY_RUN))

loc = resolve_target_location(company)
if not loc:
    raise ValueError('No se pudo resolver la ubicación destino. Abortando.')

rows, meta = load_lot_rows()
idx = build_product_and_lot_index(company, loc=loc)
items = classify_lot_rows(rows, idx, loc=loc)

counts = Counter(it['status'] for it in items)
ok_items = [it for it in items if it['status'] == 'IMPORT_OK']

print('Archivo           :', meta.get('source_file'))
print('Ubicación destino :', '%s (id=%s)' % (loc.complete_name, loc.id))
print('SET_LOT_REF       :', SET_LOT_REF)
print('A procesar (OK)   :', len(ok_items))
print('Omitidos por regla:', {k: counts[k] for k in counts if k != 'IMPORT_OK'})

Lot = env['stock.lot']
Quant = env['stock.quant']
has_exp_field = has_field('stock.lot', 'expiration_date')
has_ref_field = has_field('stock.lot', 'ref')

lots_created = 0
lots_reused = 0
applied = 0
unchanged = 0
errors = 0

sub('Ejecutando creación de lotes y ajustes (%s)' % ('SIMULACIÓN DRY_RUN' if DRY_RUN else 'EJECUCIÓN REAL'))

for it in ok_items:
    prod = it['product']
    lot_name = it['partida']
    target_qty = float(it['saldo'])
    exp_dt = to_exp_datetime_str(it['vencimiento'])

    try:
        lot = Lot.search([
            ('product_id', '=', prod.id),
            ('name', '=', lot_name),
            ('company_id', 'in', [company.id, False]),
        ], limit=1)

        if not lot:
            lot_vals = {
                'name': lot_name,
                'product_id': prod.id,
                'company_id': company.id,
            }
            if has_ref_field and SET_LOT_REF and it['despacho'] and it['despacho'] != '.':
                lot_vals['ref'] = it['despacho']
            if has_exp_field and exp_dt:
                lot_vals['expiration_date'] = exp_dt
            lot = Lot.create(lot_vals)
            lots_created += 1
        else:
            lots_reused += 1
            upd = {}
            if has_exp_field and exp_dt and (UPDATE_EXISTING_LOT_EXP or not lot.expiration_date):
                upd['expiration_date'] = exp_dt
            if has_ref_field and SET_LOT_REF and it['despacho'] and it['despacho'] != '.' and not lot.ref:
                upd['ref'] = it['despacho']
            if upd:
                lot.write(upd)

        it['lot'] = lot

        quants = Quant.search([
            ('product_id', '=', prod.id),
            ('location_id', '=', loc.id),
            ('lot_id', '=', lot.id),
            ('package_id', '=', False),
            ('owner_id', '=', False),
        ])
        if len(quants) > 1:
            raise ValueError('Múltiples quants para prod=%s lot=%s en loc=%s: %s' % (
                prod.id, lot.id, loc.id, quants.ids))

        quant = quants[0] if quants else None
        cur_qty = quant.quantity if quant else 0.0
        if abs(cur_qty - target_qty) < 1e-6:
            unchanged += 1
            it['note'] = (it['note'] + '; ' if it['note'] else '') + 'sin cambios (ya tenía %s)' % cur_qty
            continue

        q_vals = {'inventory_quantity': target_qty}
        if has_field('stock.quant', 'inventory_quantity_set'):
            q_vals['inventory_quantity_set'] = True
        if ACCOUNTING_DATE and has_field('stock.quant', 'accounting_date'):
            q_vals['accounting_date'] = ACCOUNTING_DATE

        if quant:
            quant.write(q_vals)
        else:
            q_vals.update({'product_id': prod.id, 'location_id': loc.id, 'lot_id': lot.id})
            quant = Quant.with_context(inventory_mode=True).create(q_vals)

        ctx = {'inventory_name': INVENTORY_NAME}
        if ACCOUNTING_DATE:
            ctx['force_period_date'] = ACCOUNTING_DATE
        quant.with_context(**ctx).action_apply_inventory()

        if abs(quant.quantity - target_qty) > 1e-4:
            raise ValueError('Post-apply qty=%s != expected=%s' % (quant.quantity, target_qty))

        applied += 1
        if applied <= 25:
            print('  [APPLIED] cod=%-16r lot=%-12r (id=%s) venc=%-10s %s -> %s' % (
                it['cod_articu'], lot_name, lot.id, it['vencimiento'] or '-', cur_qty, target_qty))
    except Exception as exc:
        errors += 1
        it['status'] = 'ERROR'
        it['note'] = str(exc)
        print('  [!! ERROR] fila=%s cod=%r lot=%r: %s' % (
            it['row'], it['cod_articu'], lot_name, exc))

sub('Resumen final')
print('  Lotes creados      :', lots_created)
print('  Lotes reutilizados :', lots_reused)
print('  Quants aplicados   :', applied)
print('  Sin cambios        :', unchanged)
print('  Errores            :', errors)

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
mode_tag = 'dryrun' if DRY_RUN else 'real'
csv_path = write_lot_csv('resultado_lotes_%s_%s.csv' % (mode_tag, ts), items)
print('  Reporte CSV        :', csv_path)

if DRY_RUN:
    env.cr.rollback()
    print('\n>>> DRY_RUN=True: ROLLBACK ejecutado. La base NO fue modificada.')
elif errors > 0 and not ALLOW_PARTIAL:
    env.cr.rollback()
    print('\n>>> HUBO %s ERRORES y ALLOW_PARTIAL=0: ROLLBACK ejecutado. No se guardó nada.' % errors)
else:
    env.cr.commit()
    print('\n>>> DRY_RUN=False: COMMIT ejecutado exitosamente (%s lotes aplicados).' % applied)
__EOF_AUDIT__
chmod +x ~/tmp/dim38_stock_lotes/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/dim38_stock_lotes:'; ls -R ~/tmp/dim38_stock_lotes | head -50

#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/dim38_produccion
mkdir -p ~/tmp/dim38_produccion/scripts && cd ~/tmp/dim38_produccion
cat > ~/tmp/dim38_produccion/run_all.sh <<'__EOF_AUDIT__'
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
__EOF_AUDIT__
cat > ~/tmp/dim38_produccion/scripts/_lib.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Helpers y motor unificado de planificación/ejecución para Producción (Stock/).
import csv
import json
import math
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
        os.path.expanduser('~/tmp/dim38_produccion'),
    ):
        if candidate and os.path.isdir(os.path.join(candidate, 'scripts')):
            return candidate
    return os.path.expanduser('~/tmp/dim38_produccion')


TASK_DIR = _resolve_task_dir()

# ---------------------------------------------------------------------------
# PARÁMETROS (por defecto DRY_RUN=True; para grabar usar DRY_RUN=0)
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', '')
LOCATION_ID = os.environ.get('LOCATION_ID', '')
LOCATION_NAME = os.environ.get('LOCATION_NAME', '')
DRY_RUN = _parse_bool_env('DRY_RUN', True)
FLOOR_DECIMALS = _parse_bool_env('FLOOR_DECIMALS', True)  # Redondear decimales para abajo (math.floor)
SET_LOT_REF = _parse_bool_env('SET_LOT_REF', True)
SET_BRAND = _parse_bool_env('SET_BRAND', True)
DEFAULT_CATEG_ID = os.environ.get('DEFAULT_CATEG_ID', '').strip()
ALLOW_PARTIAL = _parse_bool_env('ALLOW_PARTIAL', False)
ACCOUNTING_DATE = os.environ.get('ACCOUNTING_DATE', '').strip()
INVENTORY_NAME = os.environ.get('INVENTORY_NAME', 'Carga Stock Inicial Producción DIMAT')


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def has_field(model, fname):
    return fname in env[model]._fields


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
            print('!! LOCATION_ID=%s no existe o no es interna' % LOCATION_ID)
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
        return None
    whs = env['stock.warehouse'].search([('company_id', '=', company.id)], order='id')
    if len(whs) == 1 and whs[0].lot_stock_id:
        return whs[0].lot_stock_id
    return None


def load_dataset():
    path = os.environ.get('DATASET_FILE', '').strip() or os.path.join(TASK_DIR, 'prod_stock_dataset.json')
    with open(path, 'r', encoding='utf-8') as f:
        return json.load(f)


def to_exp_datetime_str(venc_iso):
    """Mediodía UTC para que en UTC-3 (Argentina) se muestre el día calendario exacto."""
    if not venc_iso:
        return False
    s = str(venc_iso).strip()[:10]
    if len(s) == 10 and s[4] == '-' and s[7] == '-':
        return s + ' 12:00:00'
    return False


def floor_qty(val):
    f = float(val)
    if FLOOR_DECIMALS and not f.is_integer():
        return float(math.floor(f))
    return f


def resolve_creation_defaults(company):
    """Resuelve categoría por defecto, UdM e impuestos argentinos desde la base real."""
    Tmpl = env['product.template'].with_context(active_test=False)
    sample_tmpls = Tmpl.search([('active', '=', True)], limit=500)
    categ_counts = Counter(t.categ_id.id for t in sample_tmpls if t.categ_id)

    if DEFAULT_CATEG_ID:
        categ = env['product.category'].browse(int(DEFAULT_CATEG_ID)).exists()
    elif categ_counts:
        categ = env['product.category'].browse(categ_counts.most_common(1)[0][0])
    else:
        categ = env.ref('product.product_category_all', raise_if_not_found=False)

    uom_unit = env.ref('uom.product_uom_unit', raise_if_not_found=False) or env['uom.uom'].search([], limit=1)

    Tax = env['account.tax']
    def _find_tax(use, amount):
        return Tax.search([
            ('company_id', '=', company.id),
            ('type_tax_use', '=', use),
            ('amount_type', '=', 'percent'),
            ('amount', '=', amount),
        ], order='id', limit=1)

    sale_taxes = {
        1: _find_tax('sale', 21.0),
        2: _find_tax('sale', 10.5),
        3: _find_tax('sale', 0.0),
    }
    purch_taxes = {
        1: _find_tax('purchase', 21.0),
        2: _find_tax('purchase', 10.5),
        3: _find_tax('purchase', 0.0),
    }
    return {
        'categ': categ,
        'uom': uom_unit,
        'sale_taxes': sale_taxes,
        'purch_taxes': purch_taxes,
    }


def build_product_index(company, loc=None):
    Product = env['product.product'].with_context(active_test=False)
    all_prods = Product.search([])
    active_by_code = {}
    archived_by_code = {}
    used_barcodes = set()

    for p in all_prods:
        if p.barcode:
            used_barcodes.add(p.barcode.strip())
        code = (p.default_code or '').strip()
        if not code:
            continue
        target = active_by_code if p.active else archived_by_code
        target.setdefault(code, []).append(p)

    lots_by_key = {}
    for lot in env['stock.lot'].search([('company_id', 'in', [company.id, False])]):
        lots_by_key[(lot.product_id.id, (lot.name or '').strip())] = lot

    quant_by_key = {}
    if loc:
        for q in env['stock.quant'].search([('location_id', '=', loc.id)]):
            if q.package_id or q.owner_id:
                continue
            key = (q.product_id.id, q.lot_id.id if q.lot_id else False)
            quant_by_key[key] = quant_by_key.get(key, 0.0) + q.quantity

    return {
        'active_by_code': active_by_code,
        'archived_by_code': archived_by_code,
        'used_barcodes': used_barcodes,
        'lots_by_key': lots_by_key,
        'quant_by_key': quant_by_key,
    }


def build_execution_plan(dataset, idx):
    """Construye el plan unificado por SKU combinando Saldos de stock, Saldos de Partidas y Artículos."""
    saldos_map = {r['cod_articu']: r for r in dataset['saldos']}
    partidas_by_sku = {}
    for r in dataset['partidas']:
        partidas_by_sku.setdefault(r['cod_articu'], []).append(r)
    articulos = dataset['articulos']

    all_skus = sorted(set(saldos_map) | set(partidas_by_sku))
    sku_actions = []
    stock_ops = []

    for cod in all_skus:
        s_row = saldos_map.get(cod)
        p_rows = partidas_by_sku.get(cod, [])
        art = articulos.get(cod, {})

        has_dot_lot = any(r['partida'] in ('', '.') for r in p_rows)
        valid_p_rows = [r for r in p_rows if r['partida'] not in ('', '.')]

        # Regla: si tiene partida '.' (SKIP_DOT_LOT) o no tiene partidas válidas (faltante de partida) -> SIN LOTE
        if has_dot_lot or not valid_p_rows:
            desired_mode = 'SIN_LOTE'
            reason = 'skip_dot_lot' if has_dot_lot else 'sin_partida'
        else:
            desired_mode = 'CON_LOTE'
            reason = 'con_partida'

        active_matches = idx['active_by_code'].get(cod, [])
        arch_matches = idx['archived_by_code'].get(cod, [])

        if len(active_matches) > 1:
            sku_actions.append({
                'cod_articu': cod, 'descrip': (s_row or p_rows[0])['descrip'],
                'action': 'ERROR_DUP_ODOO', 'product': None, 'target_tracking': '',
                'reason': 'Múltiples variantes activas en Odoo: %s' % [p.id for p in active_matches],
            })
            continue

        prod = active_matches[0] if active_matches else (arch_matches[0] if arch_matches else None)
        need_create = prod is None
        need_unarchive = (prod is not None and not prod.active)

        # Si el producto ya existe en Odoo con tracking='none', respetamos esa configuración
        # (nunca creamos quants con lot_id sobre un producto tracking='none').
        if prod and prod.tracking == 'none' and desired_mode == 'CON_LOTE':
            desired_mode = 'SIN_LOTE'
            reason = 'odoo_ya_sin_lote'

        target_tracking = 'lot' if desired_mode == 'CON_LOTE' else 'none'
        need_tracking_none = bool(prod and prod.tracking != 'none' and target_tracking == 'none')
        need_storable = bool(prod and not is_product_storable(prod.product_tmpl_id))

        act_tags = []
        if need_create:
            act_tags.append('CREAR')
        if need_unarchive:
            act_tags.append('DESARCHIVAR')
        if need_tracking_none:
            act_tags.append('QUITAR_LOTE(%s->none)' % prod.tracking)
        if need_storable:
            act_tags.append('MARCAR_ALMACENABLE')

        sku_actions.append({
            'cod_articu': cod,
            'descrip': art.get('name') or (s_row or p_rows[0])['descrip'],
            'action': '+'.join(act_tags) if act_tags else 'OK_EXISTENTE',
            'need_create': need_create,
            'need_unarchive': need_unarchive,
            'need_tracking_none': need_tracking_none,
            'need_storable': need_storable,
            'product': prod,
            'target_tracking': target_tracking,
            'desired_mode': desired_mode,
            'reason': reason,
            'art': art,
            'has_expiration': any(bool(r.get('vencimiento')) for r in valid_p_rows),
        })

        # Generar operaciones de stock
        if desired_mode == 'SIN_LOTE':
            raw_qty = s_row['saldo'] if s_row else sum(r['saldo'] for r in p_rows)
            qty = floor_qty(raw_qty)
            floored = (qty != raw_qty)
            if qty <= 0:
                stock_ops.append({
                    'mode': 'FLOOR_TO_ZERO', 'cod_articu': cod, 'descrip': (s_row or p_rows[0])['descrip'],
                    'partida': '', 'despacho': '', 'vencimiento': '',
                    'raw_qty': raw_qty, 'qty': qty, 'product': prod,
                    'note': 'Redondeado hacia abajo (%s -> 0), omitido' % raw_qty,
                })
            else:
                stock_ops.append({
                    'mode': 'SIN_LOTE', 'cod_articu': cod, 'descrip': (s_row or p_rows[0])['descrip'],
                    'partida': '', 'despacho': '', 'vencimiento': '',
                    'raw_qty': raw_qty, 'qty': qty, 'product': prod,
                    'note': ('redondeado %s->%s; ' % (raw_qty, qty) if floored else '') + reason,
                })
        else:
            for r in valid_p_rows:
                raw_qty = r['saldo']
                qty = floor_qty(raw_qty)
                floored = (qty != raw_qty)
                if qty <= 0:
                    stock_ops.append({
                        'mode': 'FLOOR_TO_ZERO', 'cod_articu': cod, 'descrip': r['descrip'],
                        'partida': r['partida'], 'despacho': r['despacho'], 'vencimiento': r['vencimiento'] or '',
                        'raw_qty': raw_qty, 'qty': qty, 'product': prod,
                        'note': 'Redondeado hacia abajo (%s -> 0), omitido' % raw_qty,
                    })
                else:
                    stock_ops.append({
                        'mode': 'CON_LOTE', 'cod_articu': cod, 'descrip': r['descrip'],
                        'partida': r['partida'], 'despacho': r['despacho'], 'vencimiento': r['vencimiento'] or '',
                        'raw_qty': raw_qty, 'qty': qty, 'product': prod,
                        'note': ('redondeado %s->%s' % (raw_qty, qty) if floored else ''),
                    })

    return sku_actions, stock_ops


def write_plan_csv(filename, stock_ops):
    path = os.path.join(TASK_DIR, filename)
    fields = ['mode', 'cod_articu', 'descrip', 'partida', 'despacho', 'vencimiento',
              'raw_qty', 'qty', 'odoo_product_id', 'note']
    with open(path, 'w', encoding='utf-8-sig', newline='') as f:
        w = csv.DictWriter(f, fieldnames=fields, delimiter=';')
        w.writeheader()
        for op in stock_ops:
            p = op.get('product')
            w.writerow({
                'mode': op['mode'],
                'cod_articu': op['cod_articu'],
                'descrip': op['descrip'],
                'partida': op['partida'],
                'despacho': op['despacho'],
                'vencimiento': op['vencimiento'],
                'raw_qty': op['raw_qty'],
                'qty': op['qty'],
                'odoo_product_id': p.id if p else '',
                'note': op['note'],
            })
    return path
__EOF_AUDIT__
cat > ~/tmp/dim38_produccion/scripts/00_cargar_dataset.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 00 - Desempaqueta prod_stock_dataset.json (siempre actualiza salvo KEEP_EXISTING_JSON=1)
import base64
import os
import zlib

h('00 - DATASET FINAL PRODUCCIÓN (Stock/)')

EMBEDDED_ZLIB_B64 = (
    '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'
)

target_json = os.path.join(TASK_DIR, 'prod_stock_dataset.json')
keep_existing = os.environ.get('KEEP_EXISTING_JSON', '0') == '1'

if not keep_existing or not os.path.exists(target_json):
    raw = zlib.decompress(base64.b64decode(EMBEDDED_ZLIB_B64))
    with open(target_json, 'wb') as f:
        f.write(raw)
    print('Escrito dataset embebido en:', target_json)
else:
    print('Conservando archivo existente en disco:', target_json)

ds = load_dataset()
print('Fuentes         :', ds['sources'])
print('Stats origen    :', ds['stats'])
__EOF_AUDIT__
cat > ~/tmp/dim38_produccion/scripts/01_auditoria_entorno_prod.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Auditoría de entorno Producción (solo lectura)
from collections import Counter
import odoo

h('01 - AUDITORÍA DE ENTORNO PRODUCCIÓN')
print('Odoo release:', odoo.release.version)
print('DB name     :', env.cr.dbname)

company = get_company()
loc = resolve_target_location(company)
print('Compañía    :', '%s (id=%s)' % (company.name, company.id))
print('Ubicación   :', ('%s (id=%s)' % (loc.complete_name, loc.id)) if loc else 'NO RESUELTA')

sub('Estado actual de stock en Odoo (verificando si está en 0)')
print('  Total stock.quant (todos)    :', env['stock.quant'].search_count([]))
if loc:
    q_loc = env['stock.quant'].search([('location_id', '=', loc.id)])
    print('  Quants en %-18s : %s (sum_qty=%.2f)' % (loc.complete_name, len(q_loc), sum(q_loc.mapped('quantity'))))
print('  Total stock.lot              :', env['stock.lot'].search_count([]))
print('  Total stock.move.line (done) :', env['stock.move.line'].search_count([('state', '=', 'done')]))

sub('Defaults resueltos para alta de productos')
defs = resolve_creation_defaults(company)
print('  Categoría por defecto :', defs['categ'].id, defs['categ'].complete_name if defs['categ'] else None)
print('  UdM por defecto       :', defs['uom'].id, defs['uom'].name if defs['uom'] else None)
print('  IVA Ventas (1/2/3)    :', {k: (v.id, v.name) if v else None for k, v in defs['sale_taxes'].items()})
print('  IVA Compras (1/2/3)   :', {k: (v.id, v.name) if v else None for k, v in defs['purch_taxes'].items()})
print('  Campo product_brand_id:', has_field('product.template', 'product_brand_id'))
print('  Campo use_expiration  :', has_field('product.template', 'use_expiration_date'))
print('  Campo lot.expiration  :', has_field('stock.lot', 'expiration_date'))

sub('Top categorías usadas actualmente en product.template')
cats = Counter(t.categ_id.complete_name for t in env['product.template'].search([], limit=1000) if t.categ_id)
for name, cnt in cats.most_common(10):
    print('  %-35s : %s' % (name, cnt))
__EOF_AUDIT__
cat > ~/tmp/dim38_produccion/scripts/02_auditoria_plan_prod.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Auditoría completa del plan de Producción (solo lectura)
from collections import Counter
from datetime import datetime

company = get_company()
h('02 - AUDITORÍA DE PLAN PRODUCCIÓN (%s)' % company.name)

loc = resolve_target_location(company)
ds = load_dataset()
idx = build_product_index(company, loc=loc)
sku_actions, stock_ops = build_execution_plan(ds, idx)

print('Ubicación destino :', ('%s (id=%s)' % (loc.complete_name, loc.id)) if loc else 'NO RESUELTA')
print('Total SKUs plan   :', len(sku_actions))

act_counts = Counter(a['action'] for a in sku_actions)
sub('Acciones sobre catálogo de productos')
for k, v in sorted(act_counts.items()):
    print('  %-35s : %s' % (k, v))

op_counts = Counter(op['mode'] for op in stock_ops)
sub('Operaciones de stock planificadas (%s líneas)' % len(stock_ops))
for k, v in sorted(op_counts.items()):
    qty_sum = sum(op['qty'] for op in stock_ops if op['mode'] == k)
    print('  %-20s : %s líneas | sum_qty=%.2f' % (k, v, qty_sum))

to_create = [a for a in sku_actions if a.get('need_create')]
sub('Productos a CREAR (%s)' % len(to_create))
for a in to_create:
    art = a['art']
    print('  cod=%-18r trk=%-4s ivaV=%s ivaC=%s marca=%-12r | %s' % (
        a['cod_articu'], a['target_tracking'], art.get('iva_vta'), art.get('iva_cmp'),
        art.get('brand', '')[:12], a['descrip'][:45]))

to_unarch = [a for a in sku_actions if a.get('need_unarchive')]
sub('Productos a DESARCHIVAR (%s)' % len(to_unarch))
for a in to_unarch:
    p = a['product']
    print('  cod=%-18r prod_id=%-6s trk_actual=%-4s -> %s | %s' % (
        a['cod_articu'], p.id, p.tracking, a['target_tracking'], a['descrip'][:45]))

to_none = [a for a in sku_actions if a.get('need_tracking_none')]
sub('Productos a QUITAR LOTE (tracking -> none) (%s)' % len(to_none))
for a in to_none:
    p = a['product']
    print('  cod=%-18r prod_id=%-6s motivo=%-14s (%s -> none) | %s' % (
        a['cod_articu'], p.id, a['reason'], p.tracking, a['descrip'][:40]))

floored = [op for op in stock_ops if op['raw_qty'] != op['qty']]
sub('Cantidades redondeadas hacia abajo (math.floor) (%s)' % len(floored))
for op in floored:
    print('  cod=%-18r part=%-10r %s -> %s | %s' % (
        op['cod_articu'], op['partida'], op['raw_qty'], op['qty'], op['mode']))

errors_dup = [a for a in sku_actions if a['action'] == 'ERROR_DUP_ODOO']
if errors_dup:
    sub('!! DUPLICADOS EN ODOO (%s)' % len(errors_dup))
    for a in errors_dup:
        print('  cod=%r -> %s' % (a['cod_articu'], a['reason']))

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
csv_path = write_plan_csv('plan_produccion_audit_%s.csv' % ts, stock_ops)
print('\nCSV del plan guardado en:', csv_path)
__EOF_AUDIT__
cat > ~/tmp/dim38_produccion/scripts/03_ejecutar_produccion.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 03 - Ejecución unificada de Producción (catálogo + lotes + stock inicial)
# Por defecto DRY_RUN=True (simula todo en transacción real y ejecuta ROLLBACK).
# Para grabar en BD: DRY_RUN=0 odoo-bin shell ... (o DRY_RUN=0 bash run_all.sh)
from collections import Counter
from datetime import datetime

company = get_company()
h('03 - EJECUCIÓN PRODUCCIÓN (%s) | DB=%s | DRY_RUN=%s' % (company.name, env.cr.dbname, DRY_RUN))

loc = resolve_target_location(company)
if not loc:
    raise ValueError('No se pudo resolver la ubicación destino.')

ds = load_dataset()
idx = build_product_index(company, loc=loc)
defs = resolve_creation_defaults(company)
sku_actions, stock_ops = build_execution_plan(ds, idx)

if any(a['action'] == 'ERROR_DUP_ODOO' for a in sku_actions):
    raise ValueError('Hay códigos duplicados activos en Odoo. Revisar script 02 antes de ejecutar.')

Tmpl = env['product.template'].with_context(active_test=False)
Prod = env['product.product'].with_context(active_test=False)
Lot = env['stock.lot']
Quant = env['stock.quant']

has_brand = has_field('product.template', 'product_brand_id')
Brand = env[Tmpl._fields['product_brand_id'].comodel_name] if has_brand else None
brand_cache = {}
if Brand:
    for b in Brand.search([]):
        brand_cache[b.name.strip().lower()] = b

has_exp_field = has_field('stock.lot', 'expiration_date')
has_use_exp = has_field('product.template', 'use_expiration_date')
has_ref_field = has_field('stock.lot', 'ref')

created_cnt = 0
unarchived_cnt = 0
tracking_changed_cnt = 0
storable_changed_cnt = 0
errors = 0

prod_by_code = {}

sub('Fase 1-3: Preparación de catálogo (%s)' % ('SIMULACIÓN DRY_RUN' if DRY_RUN else 'EJECUCIÓN REAL'))

for a in sku_actions:
    cod = a['cod_articu']
    prod = a['product']
    art = a['art']
    try:
        if a['need_create']:
            vals = {
                'name': a['descrip'] or cod,
                'default_code': cod,
                'type': 'consu' if has_field('product.template', 'is_storable') else 'product',
                'tracking': a['target_tracking'],
                'uom_id': defs['uom'].id,
                'uom_po_id': defs['uom'].id,
            }
            if has_field('product.template', 'is_storable'):
                vals['is_storable'] = True
            if defs['categ']:
                vals['categ_id'] = defs['categ'].id
            if has_use_exp and a['target_tracking'] == 'lot' and a['has_expiration']:
                vals['use_expiration_date'] = True

            iva_v = defs['sale_taxes'].get(art.get('iva_vta'))
            if iva_v:
                vals['taxes_id'] = [(6, 0, [iva_v.id])]
            iva_c = defs['purch_taxes'].get(art.get('iva_cmp'))
            if iva_c:
                vals['supplier_taxes_id'] = [(6, 0, [iva_c.id])]

            bar = (art.get('barcode') or '').strip()
            if bar and bar not in idx['used_barcodes']:
                vals['barcode'] = bar
                idx['used_barcodes'].add(bar)

            brand_name = (art.get('brand') or '').strip()
            if Brand and SET_BRAND and brand_name:
                b_rec = brand_cache.get(brand_name.lower())
                if not b_rec:
                    b_rec = Brand.create({'name': brand_name})
                    brand_cache[brand_name.lower()] = b_rec
                vals['product_brand_id'] = b_rec.id
            elif brand_name:
                vals['description_sale'] = brand_name

            tmpl = Tmpl.create(vals)
            prod = tmpl.product_variant_id
            created_cnt += 1
            if created_cnt <= 25:
                print('  [CREATED] cod=%-18r prod_id=%-6s trk=%-4s | %s' % (
                    cod, prod.id, tmpl.tracking, tmpl.name[:40]))
        else:
            tmpl = prod.product_tmpl_id
            if a['need_unarchive']:
                tmpl.write({'active': True})
                if not prod.active:
                    prod.write({'active': True})
                unarchived_cnt += 1
                print('  [UNARCHIVED] cod=%-18r prod_id=%-6s' % (cod, prod.id))

            upd = {}
            if a['need_storable']:
                if has_field('product.template', 'is_storable'):
                    upd['is_storable'] = True
                else:
                    upd['type'] = 'product'
                storable_changed_cnt += 1

            if a['need_tracking_none']:
                q_nonzero = Quant.search_count([('product_id', '=', prod.id), ('quantity', '!=', 0)])
                m_cnt = env['stock.move.line'].search_count([('product_id', '=', prod.id), ('state', '=', 'done')])
                if q_nonzero or m_cnt:
                    raise ValueError('No se puede quitar lote: tiene quants=%s o move_lines=%s' % (q_nonzero, m_cnt))
                upd['tracking'] = 'none'
                if has_use_exp and tmpl.use_expiration_date:
                    upd['use_expiration_date'] = False
                tracking_changed_cnt += 1

            if upd:
                tmpl.write(upd)

        prod_by_code[cod] = prod
    except Exception as exc:
        errors += 1
        print('  [!! ERROR CATÁLOGO] cod=%r: %s' % (cod, exc))

sub('Fase 4-5: Carga de stock inicial (%s operaciones)' % len(stock_ops))

lots_created = 0
lots_reused = 0
applied_sin_lote = 0
applied_con_lote = 0
unchanged_cnt = 0
skipped_zero_floor = 0

for op in stock_ops:
    if op['mode'] == 'FLOOR_TO_ZERO':
        skipped_zero_floor += 1
        continue

    cod = op['cod_articu']
    prod = prod_by_code.get(cod) or op.get('product')
    if not prod:
        errors += 1
        op['mode'] = 'ERROR'
        op['note'] = 'Producto no disponible tras fase catálogo'
        continue
    op['product'] = prod

    try:
        lot = None
        if op['mode'] == 'CON_LOTE':
            lot_name = op['partida']
            lot = Lot.search([
                ('product_id', '=', prod.id),
                ('name', '=', lot_name),
                ('company_id', 'in', [company.id, False]),
            ], limit=1)
            exp_dt = to_exp_datetime_str(op['vencimiento'])
            if not lot:
                lot_vals = {'name': lot_name, 'product_id': prod.id, 'company_id': company.id}
                if has_ref_field and SET_LOT_REF and op['despacho'] and op['despacho'] != '.':
                    lot_vals['ref'] = op['despacho']
                if has_exp_field and exp_dt:
                    lot_vals['expiration_date'] = exp_dt
                lot = Lot.create(lot_vals)
                lots_created += 1
            else:
                lots_reused += 1

        target_qty = float(op['qty'])
        domain = [
            ('product_id', '=', prod.id),
            ('location_id', '=', loc.id),
            ('lot_id', '=', lot.id if lot else False),
            ('package_id', '=', False),
            ('owner_id', '=', False),
        ]
        quants = Quant.search(domain)
        if len(quants) > 1:
            raise ValueError('Múltiples quants para prod=%s lot=%s' % (prod.id, lot.id if lot else False))

        quant = quants[0] if quants else None
        cur_qty = quant.quantity if quant else 0.0
        if abs(cur_qty - target_qty) < 1e-6:
            unchanged_cnt += 1
            continue

        q_vals = {'inventory_quantity': target_qty}
        if has_field('stock.quant', 'inventory_quantity_set'):
            q_vals['inventory_quantity_set'] = True
        if ACCOUNTING_DATE and has_field('stock.quant', 'accounting_date'):
            q_vals['accounting_date'] = ACCOUNTING_DATE

        if quant:
            quant.write(q_vals)
        else:
            q_vals.update({'product_id': prod.id, 'location_id': loc.id})
            if lot:
                q_vals['lot_id'] = lot.id
            quant = Quant.with_context(inventory_mode=True).create(q_vals)

        ctx = {'inventory_name': INVENTORY_NAME}
        if ACCOUNTING_DATE:
            ctx['force_period_date'] = ACCOUNTING_DATE
        quant.with_context(**ctx).action_apply_inventory()

        if abs(quant.quantity - target_qty) > 1e-4:
            raise ValueError('Post-apply qty=%s != expected=%s' % (quant.quantity, target_qty))

        if lot:
            applied_con_lote += 1
        else:
            applied_sin_lote += 1
    except Exception as exc:
        errors += 1
        op['mode'] = 'ERROR'
        op['note'] = str(exc)
        print('  [!! ERROR STOCK] cod=%r part=%r: %s' % (cod, op['partida'], exc))

sub('Resumen final')
print('  Productos creados           :', created_cnt)
print('  Productos desarchivados     :', unarchived_cnt)
print('  Tracking pasado a none      :', tracking_changed_cnt)
print('  Marcados almacenables       :', storable_changed_cnt)
print('  Lotes creados / reutilizados:', lots_created, '/', lots_reused)
print('  Quants aplicados SIN LOTE   :', applied_sin_lote)
print('  Quants aplicados CON LOTE   :', applied_con_lote)
print('  Sin cambios                 :', unchanged_cnt)
print('  Omitidos por floor -> 0     :', skipped_zero_floor)
print('  Errores                     :', errors)

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
mode_tag = 'dryrun' if DRY_RUN else 'real'
csv_path = write_plan_csv('resultado_produccion_%s_%s.csv' % (mode_tag, ts), stock_ops)
print('  Reporte CSV                 :', csv_path)

if DRY_RUN:
    env.cr.rollback()
    print('\n>>> DRY_RUN=True: ROLLBACK ejecutado. La base NO fue modificada.')
elif errors > 0 and not ALLOW_PARTIAL:
    env.cr.rollback()
    print('\n>>> HUBO %s ERRORES y ALLOW_PARTIAL=0: ROLLBACK ejecutado. No se guardó nada.' % errors)
else:
    env.cr.commit()
    print('\n>>> DRY_RUN=False: COMMIT ejecutado exitosamente en %s.' % env.cr.dbname)
__EOF_AUDIT__
chmod +x ~/tmp/dim38_produccion/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/dim38_produccion:'; ls -R ~/tmp/dim38_produccion | head -50

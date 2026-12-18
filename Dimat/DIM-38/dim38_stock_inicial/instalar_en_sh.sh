#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/dim38_stock_inicial
mkdir -p ~/tmp/dim38_stock_inicial/scripts && cd ~/tmp/dim38_stock_inicial
cat > ~/tmp/dim38_stock_inicial/run_all.sh <<'__EOF_AUDIT__'
#!/bin/bash
# Ejecuta todos los scripts scripts/[0-9]*.py con odoo-bin shell y genera un zip con los .txt y .csv resultantes.
# Uso:  bash ~/tmp/dim38_stock_inicial/run_all.sh                 (DRY_RUN=1 por defecto)
#       DRY_RUN=0 bash ~/tmp/dim38_stock_inicial/run_all.sh       (importación real con commit)
#       DB=otra_base bash ~/tmp/dim38_stock_inicial/run_all.sh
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

# 00 - Entorno
{
  echo "Fecha: $(date)"
  echo "Host: $(hostname)"
  echo "DB: ${DB:-<odoo.conf>}"
  echo "DRY_RUN: ${DRY_RUN:-1}"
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
  echo ">> Ejecutando $n ..."
  echo "exec(open('$BASE/scripts/_lib.py').read()); exec(open('$f').read())" \
    | odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/$n.txt" 2>&1
done

# Mover los CSV recién generados en BASE al directorio de resultados para incluirlos en el ZIP
mv "$BASE"/auditoria_cruce_*.csv "$OUT"/ 2>/dev/null || true
mv "$BASE"/pendientes_cliente_*.csv "$OUT"/ 2>/dev/null || true
mv "$BASE"/resultado_importacion_*.csv "$OUT"/ 2>/dev/null || true

# Zip con python (no depende del binario zip)
python3 -c "import shutil,sys; print(shutil.make_archive(sys.argv[1], 'zip', sys.argv[2], sys.argv[3]))" \
  "$BASE/${TASK}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos:"; ls -la "$OUT"
echo "Con errores:"; grep -l "Traceback\|!! ERROR" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${TS}.zip  (descargar desde pestaña Editor)"
__EOF_AUDIT__
cat > ~/tmp/dim38_stock_inicial/scripts/_lib.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Helpers comunes y reglas de negocio compartidas para auditoría e importación de stock inicial.
# Se ejecuta dentro de `odoo-bin shell` (`env` ya existe como superusuario).
import csv
import html
import inspect
import json
import os
import re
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
        os.path.expanduser('~/tmp/dim38_stock_inicial'),
    ):
        if candidate and os.path.isdir(os.path.join(candidate, 'scripts')):
            return candidate
    return os.path.expanduser('~/tmp/dim38_stock_inicial')


TASK_DIR = _resolve_task_dir()

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA (editables acá o vía variables de entorno)
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', '')
LOCATION_ID = os.environ.get('LOCATION_ID', '')
LOCATION_NAME = os.environ.get('LOCATION_NAME', '')
DRY_RUN = _parse_bool_env('DRY_RUN', True)
SKIP_LOT_TRACKED = _parse_bool_env('SKIP_LOT_TRACKED', True)
SKIP_DECIMALS = _parse_bool_env('SKIP_DECIMALS', True)
SKIP_ZERO = _parse_bool_env('SKIP_ZERO', True)
SKIP_NEGATIVES = True  # Nunca importar cantidades negativas
ALLOW_PARTIAL = _parse_bool_env('ALLOW_PARTIAL', False)
ACCOUNTING_DATE = os.environ.get('ACCOUNTING_DATE', '').strip()
INVENTORY_NAME = os.environ.get('INVENTORY_NAME', 'Carga Stock Inicial DIMAT')


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def fmt(rec, fname, max_len=None):
    field = rec._fields[fname]
    try:
        val = rec[fname]
    except Exception as e:
        return '<error leyendo: %s>' % e
    if field.type == 'binary':
        return '<binario vacío>' if not val else '<binario %s bytes>' % len(val)
    if field.type == 'many2one':
        return '%s (id=%s)' % (val.display_name, val.id) if val else False
    if field.type in ('one2many', 'many2many'):
        if not val:
            return '[]'
        items = ', '.join('%s(id=%s)' % (r.display_name, r.id) for r in val[:20])
        return '%s registros: %s%s' % (len(val), items, ' ...' if len(val) > 20 else '')
    if max_len and isinstance(val, str) and len(val) > max_len:
        return val[:max_len] + '... <truncado, %s chars>' % len(val)
    return val


def dump(rec, prefixes=None, names=None, max_len=300, full=None):
    """Imprime campos de `rec` cuyo nombre está en `names` o empieza con algún `prefixes`."""
    full = full or []
    for fname in sorted(rec._fields):
        if (names and fname in names) or (prefixes and fname.startswith(tuple(prefixes))):
            print('  %-45s %s' % (fname, fmt(rec, fname, None if fname in full else max_len)))


def strip_html(s):
    return html.unescape(re.sub(r'<[^>]+>', ' ', s or '')).strip()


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


def safe(fn, *args, **kwargs):
    """Ejecuta fn y, si falla, imprime el traceback y devuelve None (el script sigue)."""
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None


def has_field(model, fname):
    return fname in env[model]._fields


def method_sources(model, methods, only_custom=True):
    """Para cada método, lista qué módulos lo definen (MRO) e imprime la fuente de los no core."""
    cls = type(env[model])
    for meth in methods:
        definers = [k for k in cls.__mro__ if meth in k.__dict__]
        if not definers:
            continue
        sub('%s.%s' % (model, meth))
        for k in definers:
            fn = k.__dict__[meth]
            try:
                path = (inspect.getsourcefile(fn) or '?').replace('\\', '/')
            except Exception:
                path = '?'
            print('  definido en: %s  (%s)' % (k.__module__, path))
            custom = '/src/user/' in path
            if not only_custom or custom:
                try:
                    print('    ' + inspect.getsource(fn).replace('\n', '\n    '))
                except Exception as e:
                    print('    <sin fuente: %s>' % e)


def is_product_storable(tmpl):
    """Compatible con Odoo 16/17 (type='product') y Odoo 18/19 (is_storable=True)."""
    if has_field('product.template', 'is_storable'):
        return bool(tmpl.is_storable)
    return tmpl.type == 'product'


def resolve_target_location(company):
    """Resuelve la ubicación interna destino de forma segura sin adivinar si es ambigua."""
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
        print('!! LOCATION_NAME=%r es ambiguo o no encontrado. Coincidencias: %s' % (
            LOCATION_NAME, [(l.id, l.complete_name) for l in locs]))
        return None

    whs = env['stock.warehouse'].search([('company_id', '=', company.id)], order='id')
    if len(whs) == 1 and whs[0].lot_stock_id:
        return whs[0].lot_stock_id

    print('!! Hay %s almacenes en %s; especificá LOCATION_ID o LOCATION_NAME:' % (len(whs), company.name))
    for wh in whs:
        print('   Almacén: %s (%s) -> lot_stock_id=%s (%s)' % (
            wh.name, wh.code, wh.lot_stock_id.id, wh.lot_stock_id.complete_name))
    return None


def load_stock_rows():
    """Carga filas desde STOCK_FILE (.xls/.xlsx/.json) o saldos_stock.json generado por 00_cargar_dataset.py."""
    stock_file = os.environ.get('STOCK_FILE', '').strip()
    json_candidate = os.path.join(TASK_DIR, 'saldos_stock.json')
    chosen = stock_file or json_candidate

    if chosen.lower().endswith('.xls'):
        import xlrd
        wb = xlrd.open_workbook(chosen)
        sh = wb.sheet_by_index(0)
        headers = [str(sh.cell_value(0, c)).strip() for c in range(sh.ncols)]
        rows = []
        for r in range(1, sh.nrows):
            cod_raw = str(sh.cell_value(r, 2))
            rows.append({
                'row': r + 1,
                'cod_deposi': str(sh.cell_value(r, 0)).strip(),
                'nom_deposi': str(sh.cell_value(r, 1)).strip(),
                'cod_articu_raw': cod_raw,
                'cod_articu': cod_raw.strip(),
                'descrip': str(sh.cell_value(r, 3)).strip(),
                'unidad': str(sh.cell_value(r, 4)).strip(),
                'saldo': float(sh.cell_value(r, 5)),
            })
        return rows, {'source_file': os.path.basename(chosen), 'headers': headers}

    with open(chosen, 'r', encoding='utf-8') as f:
        data = json.load(f)
    return data['records'], {'source_file': data.get('source_file', os.path.basename(chosen)),
                             'headers': data.get('headers', [])}


def build_product_index():
    """Indexa todos los product.product (activos y archivados) en memoria por default_code."""
    Product = env['product.product'].with_context(active_test=False)
    all_prods = Product.search([])
    active_by_code = {}
    archived_by_code = {}
    lower_active = {}

    for p in all_prods:
        code = (p.default_code or '').strip()
        if not code:
            continue
        is_act = bool(p.active and p.product_tmpl_id.active)
        target = active_by_code if is_act else archived_by_code
        target.setdefault(code, []).append(p)
        if is_act:
            lower_active.setdefault(code.lower(), []).append(p)

    return {
        'all_count': len(all_prods),
        'active_by_code': active_by_code,
        'archived_by_code': archived_by_code,
        'lower_active': lower_active,
    }


def classify_stock_rows(rows, prod_index, loc=None):
    """Clasifica cada fila del archivo contra el catálogo de Odoo y quants existentes."""
    file_counts = Counter(r['cod_articu'] for r in rows)

    quant_by_prod = {}
    lot_quant_prods = set()
    reserved_by_prod = {}
    all_loc_prods = set()
    if loc:
        quants = env['stock.quant'].search([('location_id', '=', loc.id)])
        for q in quants:
            pid = q.product_id.id
            all_loc_prods.add(pid)
            if not q.lot_id and not q.package_id and not q.owner_id:
                quant_by_prod[pid] = quant_by_prod.get(pid, 0.0) + q.quantity
            else:
                lot_quant_prods.add(pid)
            if q.reserved_quantity:
                reserved_by_prod[pid] = reserved_by_prod.get(pid, 0.0) + q.reserved_quantity

    results = []
    matched_prod_ids = set()

    for r in rows:
        code = r['cod_articu']
        saldo = float(r['saldo'])
        base = {
            'row': r['row'],
            'cod_deposi': r['cod_deposi'],
            'cod_articu_raw': r['cod_articu_raw'],
            'cod_articu': code,
            'descrip': r['descrip'],
            'unidad': r['unidad'],
            'saldo': saldo,
            'product': None,
            'current_qty': None,
            'reserved_qty': 0.0,
            'has_extra_quants': False,
            'note': '',
        }

        if file_counts[code] > 1:
            base['status'] = 'DUP_IN_FILE'
            base['note'] = 'Código repetido %s veces en archivo' % file_counts[code]
            results.append(base)
            continue

        active_matches = prod_index['active_by_code'].get(code, [])
        if len(active_matches) > 1:
            base['status'] = 'DUP_IN_ODOO'
            base['note'] = 'IDs en Odoo: %s' % [p.id for p in active_matches]
            results.append(base)
            continue

        if not active_matches:
            arch_matches = prod_index['archived_by_code'].get(code, [])
            if arch_matches:
                base['status'] = 'ARCHIVED'
                base['product'] = arch_matches[0]
                base['note'] = 'Producto archivado id=%s' % [p.id for p in arch_matches]
                results.append(base)
                continue
            ci_matches = prod_index['lower_active'].get(code.lower(), [])
            base['status'] = 'NOT_FOUND'
            if ci_matches:
                base['note'] = 'Coincidencia solo sin distinguir mayús/minús: %s' % [
                    (p.id, p.default_code) for p in ci_matches]
            results.append(base)
            continue

        prod = active_matches[0]
        matched_prod_ids.add(prod.id)
        base['product'] = prod
        base['current_qty'] = quant_by_prod.get(prod.id, 0.0) if loc else None
        base['reserved_qty'] = reserved_by_prod.get(prod.id, 0.0)
        base['has_extra_quants'] = prod.id in lot_quant_prods

        if saldo < 0 and SKIP_NEGATIVES:
            base['status'] = 'SKIP_NEGATIVE'
            base['note'] = 'Saldo negativo en archivo'
            results.append(base)
            continue

        if saldo == 0 and SKIP_ZERO:
            base['status'] = 'SKIP_ZERO'
            if base['current_qty'] and abs(base['current_qty']) > 1e-6:
                base['note'] = 'En staging tiene qty=%s (se deja intacto)' % base['current_qty']
            results.append(base)
            continue

        if not is_product_storable(prod.product_tmpl_id):
            base['status'] = 'NOT_STORABLE'
            base['note'] = 'type=%s, is_storable=%s' % (
                prod.product_tmpl_id.type,
                prod.product_tmpl_id.is_storable if has_field('product.template', 'is_storable') else 'N/A',
            )
            results.append(base)
            continue

        if prod.tracking != 'none' and SKIP_LOT_TRACKED:
            base['status'] = 'SKIP_TRACKING'
            base['note'] = 'tracking=%s (requiere lote/serie)' % prod.tracking
            results.append(base)
            continue

        if not saldo.is_integer() and SKIP_DECIMALS:
            base['status'] = 'SKIP_DECIMAL'
            base['note'] = 'Cantidad fraccionaria (%s), UdM=%s (rounding=%s)' % (
                saldo, prod.uom_id.name, prod.uom_id.rounding)
            results.append(base)
            continue

        notes = []
        if r['cod_articu_raw'] != code:
            notes.append('espacio normalizado')
        if base['reserved_qty']:
            notes.append('reservado=%s' % base['reserved_qty'])
        if base['has_extra_quants']:
            notes.append('tiene quants con lote/paquete en staging')
        base['status'] = 'IMPORT_OK'
        base['note'] = '; '.join(notes)
        results.append(base)

    untouched_loc_prods = all_loc_prods - matched_prod_ids
    return results, untouched_loc_prods


def write_audit_csv(filename, items):
    path = os.path.join(TASK_DIR, filename)
    fields = ['row', 'status', 'cod_deposi', 'cod_articu', 'descrip', 'unidad', 'saldo',
              'odoo_product_id', 'odoo_default_code', 'odoo_name', 'odoo_tracking',
              'odoo_uom', 'current_qty', 'reserved_qty', 'note']
    with open(path, 'w', encoding='utf-8-sig', newline='') as f:
        w = csv.DictWriter(f, fieldnames=fields, delimiter=';')
        w.writeheader()
        for it in items:
            p = it.get('product')
            w.writerow({
                'row': it['row'],
                'status': it['status'],
                'cod_deposi': it['cod_deposi'],
                'cod_articu': it['cod_articu'],
                'descrip': it['descrip'],
                'unidad': it['unidad'],
                'saldo': it['saldo'],
                'odoo_product_id': p.id if p else '',
                'odoo_default_code': p.default_code if p else '',
                'odoo_name': p.display_name if p else '',
                'odoo_tracking': p.tracking if p else '',
                'odoo_uom': p.uom_id.name if p else '',
                'current_qty': it['current_qty'] if it['current_qty'] is not None else '',
                'reserved_qty': it['reserved_qty'],
                'note': it['note'],
            })
    return path
__EOF_AUDIT__
cat > ~/tmp/dim38_stock_inicial/scripts/00_cargar_dataset.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 00 - Desempaqueta el dataset embebido en saldos_stock.json (siempre actualiza salvo KEEP_EXISTING_JSON=1)
import base64
import os
import zlib

h('00 - DATASET DE STOCK INICIAL')

EMBEDDED_ZLIB_B64 = (
    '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'
)

target_json = os.path.join(TASK_DIR, 'saldos_stock.json')
keep_existing = os.environ.get('KEEP_EXISTING_JSON', '0') == '1'

if not keep_existing or not os.path.exists(target_json):
    raw = zlib.decompress(base64.b64decode(EMBEDDED_ZLIB_B64))
    with open(target_json, 'wb') as f:
        f.write(raw)
    print('Escrito dataset embebido en:', target_json)
else:
    print('Conservando archivo existente en disco:', target_json)

rows, meta = load_stock_rows()
print('Archivo origen :', meta.get('source_file'))
print('Total filas    :', len(rows))
print('Positivos (>0) :', sum(1 for r in rows if r['saldo'] > 0))
print('Ceros (==0)    :', sum(1 for r in rows if r['saldo'] == 0))
print('Negativos (<0) :', sum(1 for r in rows if r['saldo'] < 0))
print('Decimales (>0) :', sum(1 for r in rows if r['saldo'] > 0 and not float(r['saldo']).is_integer()))
print('Espacios inicio/fin:', sum(1 for r in rows if r['cod_articu_raw'] != r['cod_articu']))
__EOF_AUDIT__
cat > ~/tmp/dim38_stock_inicial/scripts/01_auditoria_entorno_odoo.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Auditoría de entorno Odoo (solo lectura): versión, compañías, almacenes, ubicaciones, categorías y módulos.
import odoo

h('01 - AUDITORÍA DE ENTORNO ODOO')
print('Odoo release:', odoo.release.version, '| info:', odoo.release.version_info)
print('DB name     :', env.cr.dbname)
print('TASK_DIR    :', TASK_DIR)

sub('Compañías')
for c in env['res.company'].search([], order='id'):
    print('  id=%-3s name=%r currency=%s' % (c.id, c.name, c.currency_id.name))

company = get_company()
print('\nCompañía seleccionada: %s (id=%s)' % (company.name, company.id))

sub('Almacenes (stock.warehouse)')
for wh in env['stock.warehouse'].search([('company_id', 'in', [company.id, False])], order='id'):
    print('  id=%-3s code=%-6r name=%-25r lot_stock_id=%s (%s)' % (
        wh.id, wh.code, wh.name, wh.lot_stock_id.id, wh.lot_stock_id.complete_name))

sub('Ubicaciones internas (stock.location usage=internal)')
Loc = env['stock.location'].with_context(active_test=False)
for loc in Loc.search([('usage', '=', 'internal'), ('company_id', 'in', [company.id, False])], order='id'):
    quants = env['stock.quant'].search([('location_id', '=', loc.id)])
    total_qty = sum(quants.mapped('quantity'))
    print('  id=%-4s active=%-5s name=%-45r quants=%-5s sum_qty=%.2f' % (
        loc.id, loc.active, loc.complete_name, len(quants), total_qty))

target_loc = resolve_target_location(company)
print('\nUbicación destino auto-resuelta:', ('%s (id=%s)' % (target_loc.complete_name, target_loc.id)) if target_loc else 'NINGUNA (revisar)')

sub('Categorías de producto (valuación / costeo)')
for cat in env['product.category'].search([], order='id')[:30]:
    val = cat.property_valuation if has_field('product.category', 'property_valuation') else 'N/A'
    cost = cat.property_cost_method if has_field('product.category', 'property_cost_method') else 'N/A'
    print('  id=%-4s %-40r valuation=%-18s cost=%s' % (cat.id, cat.complete_name, val, cost))

sub('Resumen catálogo product.product')
Product = env['product.product'].with_context(active_test=False)
all_p = Product.search([])
act_p = all_p.filtered('active')
stor_p = act_p.filtered(lambda p: is_product_storable(p.product_tmpl_id))
lot_p = act_p.filtered(lambda p: p.tracking == 'lot')
ser_p = act_p.filtered(lambda p: p.tracking == 'serial')
no_code = act_p.filtered(lambda p: not (p.default_code or '').strip())
print('  Total (incl. archivados): %s' % len(all_p))
print('  Activos                 : %s' % len(act_p))
print('  Almacenables activos    : %s' % len(stor_p))
print('  Tracking=lot activos    : %s' % len(lot_p))
print('  Tracking=serial activos : %s' % len(ser_p))
print('  Activos sin default_code: %s' % len(no_code))

sub('Módulos instalados no Odoo S.A.')
mods = env['ir.module.module'].search([('state', '=', 'installed')])
custom_mods = [m for m in mods if 'Odoo S.A.' not in (m.author or '')]
for m in sorted(custom_mods, key=lambda x: x.name):
    print('  %-35s v=%-15s author=%r' % (m.name, m.latest_version, m.author))
if not custom_mods:
    print('  (ninguno)')

sub('Overrides sobre stock.quant (MRO custom)')
method_sources('stock.quant', ['action_apply_inventory', '_get_inventory_move_values'], only_custom=True)
__EOF_AUDIT__
cat > ~/tmp/dim38_stock_inicial/scripts/02_auditoria_cruce_stock.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Auditoría de cruce entre el archivo de saldos y Odoo (solo lectura).
from collections import Counter
from datetime import datetime

company = get_company()
h('02 - AUDITORÍA DE CRUCE ARCHIVO vs ODOO (%s)' % company.name)

rows, meta = load_stock_rows()
loc = resolve_target_location(company)
print('Archivo fuente     :', meta.get('source_file'))
print('Ubicación destino  :', ('%s (id=%s)' % (loc.complete_name, loc.id)) if loc else 'NO RESUELTA')
print('Reglas activas     : SKIP_LOT_TRACKED=%s | SKIP_DECIMALS=%s | SKIP_ZERO=%s | SKIP_NEGATIVES=%s' % (
    SKIP_LOT_TRACKED, SKIP_DECIMALS, SKIP_ZERO, SKIP_NEGATIVES))

prod_index = build_product_index()
items, untouched_prods = classify_stock_rows(rows, prod_index, loc=loc)

counts = Counter(it['status'] for it in items)
sub('Resumen de clasificación (%s filas)' % len(items))
for st in ('IMPORT_OK', 'SKIP_ZERO', 'SKIP_NEGATIVE', 'SKIP_TRACKING', 'SKIP_DECIMAL',
           'NOT_FOUND', 'ARCHIVED', 'NOT_STORABLE', 'DUP_IN_ODOO', 'DUP_IN_FILE'):
    print('  %-18s : %s' % (st, counts.get(st, 0)))

import_ok = [it for it in items if it['status'] == 'IMPORT_OK']
print('\n  Total unidades a cargar (IMPORT_OK): %.4f' % sum(it['saldo'] for it in import_ok))
print('  Productos en ubicación destino NO presentes en archivo (quants de prueba intactos): %s' % len(untouched_prods))

def _print_group(title, status_list, limit=200, filter_fn=None):
    grp = [it for it in items if it['status'] in status_list and (not filter_fn or filter_fn(it))]
    sub('%s (%s casos)' % (title, len(grp)))
    for it in grp[:limit]:
        p = it.get('product')
        p_info = ('id=%s tracking=%s uom=%s cur_qty=%s' % (
            p.id, p.tracking, p.uom_id.name, it['current_qty'])) if p else '-'
        print('  fila=%-4s cod=%-20r saldo=%-10s | %s | %s | %s' % (
            it['row'], it['cod_articu'], it['saldo'], it['descrip'][:35], p_info, it['note']))
    if len(grp) > limit:
        print('  ... (%s más, ver CSV de auditoría)' % (len(grp) - limit))

_print_group('Excluidos por Lote/Serie en Odoo (SKIP_TRACKING)', ['SKIP_TRACKING'], limit=100)
_print_group('Excluidos por Decimales (SKIP_DECIMAL)', ['SKIP_DECIMAL'], limit=100)
_print_group('No encontrados con SALDO > 0 - POSIBLES NUEVOS (CRÍTICO)', ['NOT_FOUND'], limit=1000, filter_fn=lambda x: x['saldo'] > 0)
_print_group('No encontrados con SALDO <= 0', ['NOT_FOUND'], limit=30, filter_fn=lambda x: x['saldo'] <= 0)
_print_group('Archivados en Odoo con SALDO > 0 - CONSULTAR DESARCHIVAR', ['ARCHIVED'], limit=1000, filter_fn=lambda x: x['saldo'] > 0)
_print_group('No almacenables / Duplicados', ['NOT_STORABLE', 'DUP_IN_ODOO', 'DUP_IN_FILE'], limit=100)
_print_group('Saldos Negativos en archivo (NO se importan)', ['SKIP_NEGATIVE'], limit=100)
_print_group('Saldos 0 en archivo que tienen stock previo en Staging', ['SKIP_ZERO'], limit=100,
             filter_fn=lambda x: x['current_qty'] and abs(x['current_qty']) > 1e-6)
_print_group('IMPORT_OK con alertas (reservas / lotes previos / espacios)', ['IMPORT_OK'], limit=100,
             filter_fn=lambda x: bool(x['note']))

sub('Muestra primeros 25 IMPORT_OK')
for it in import_ok[:25]:
    p = it['product']
    print('  fila=%-4s cod=%-18r -> prod_id=%-6s cur=%-8s -> new=%-8s (%s)' % (
        it['row'], it['cod_articu'], p.id, it['current_qty'], it['saldo'], p.name[:40]))

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
csv_path = write_audit_csv('auditoria_cruce_%s.csv' % ts, items)
pend_items = [it for it in items if it['saldo'] > 0 and it['status'] in (
    'NOT_FOUND', 'ARCHIVED', 'SKIP_DECIMAL', 'NOT_STORABLE', 'DUP_IN_ODOO', 'DUP_IN_FILE')]
pend_path = write_audit_csv('pendientes_cliente_%s.csv' % ts, pend_items)
print('\nCSV de auditoría completo guardado en:', csv_path)
print('CSV de pendientes cliente (sin lotes) :', pend_path, '(%s filas)' % len(pend_items))
__EOF_AUDIT__
cat > ~/tmp/dim38_stock_inicial/scripts/03_importar_stock.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 03 - Importación de Stock Inicial vía stock.quant + action_apply_inventory()
# Por defecto DRY_RUN=True (simula todo en transacción real y ejecuta ROLLBACK).
# Para grabar en BD: DRY_RUN=0 odoo-bin shell ... (o DRY_RUN=0 bash run_all.sh)
from collections import Counter
from datetime import datetime

company = get_company()
h('03 - IMPORTACIÓN DE STOCK INICIAL (%s) | DRY_RUN=%s' % (company.name, DRY_RUN))

loc = resolve_target_location(company)
if not loc:
    raise ValueError('No se pudo resolver la ubicación destino. Abortando.')

rows, meta = load_stock_rows()
prod_index = build_product_index()
items, untouched_prods = classify_stock_rows(rows, prod_index, loc=loc)

counts = Counter(it['status'] for it in items)
import_ok = [it for it in items if it['status'] == 'IMPORT_OK']

print('Archivo           :', meta.get('source_file'))
print('Ubicación destino :', '%s (id=%s)' % (loc.complete_name, loc.id))
print('Fecha contable    :', ACCOUNTING_DATE or '(default de Odoo)')
print('A procesar (OK)   :', len(import_ok))
print('Omitidos por regla:', {k: counts[k] for k in counts if k != 'IMPORT_OK'})
print('Quants no tocados :', len(untouched_prods))

Quant = env['stock.quant']
applied = 0
unchanged = 0
errors = 0

sub('Ejecutando ajustes de inventario (%s)' % ('SIMULACIÓN DRY_RUN' if DRY_RUN else 'EJECUCIÓN REAL'))

for it in import_ok:
    prod = it['product']
    target_qty = float(it['saldo'])

    def _apply_one():
        quants = Quant.search([
            ('product_id', '=', prod.id),
            ('location_id', '=', loc.id),
            ('lot_id', '=', False),
            ('package_id', '=', False),
            ('owner_id', '=', False),
        ])
        if len(quants) > 1:
            raise ValueError('Múltiples quants sin lote para prod=%s en loc=%s: %s' % (
                prod.id, loc.id, quants.ids))

        quant = quants[0] if quants else None
        cur_qty = quant.quantity if quant else 0.0
        if abs(cur_qty - target_qty) < 1e-6:
            return 'UNCHANGED', cur_qty

        vals = {'inventory_quantity': target_qty}
        if has_field('stock.quant', 'inventory_quantity_set'):
            vals['inventory_quantity_set'] = True
        if ACCOUNTING_DATE and has_field('stock.quant', 'accounting_date'):
            vals['accounting_date'] = ACCOUNTING_DATE

        if quant:
            quant.write(vals)
        else:
            vals.update({'product_id': prod.id, 'location_id': loc.id})
            quant = Quant.with_context(inventory_mode=True).create(vals)

        ctx = {'inventory_name': INVENTORY_NAME}
        if ACCOUNTING_DATE:
            ctx['force_period_date'] = ACCOUNTING_DATE
        quant.with_context(**ctx).action_apply_inventory()

        if abs(quant.quantity - target_qty) > 1e-4:
            raise ValueError('Post-apply qty=%s != expected=%s' % (quant.quantity, target_qty))
        return 'APPLIED', cur_qty

    try:
        res_state, prev_qty = _apply_one()
        if res_state == 'UNCHANGED':
            unchanged += 1
            it['note'] = (it['note'] + '; ' if it['note'] else '') + 'sin cambios (ya tenía %s)' % prev_qty
        else:
            applied += 1
            if applied <= 25:
                print('  [APPLIED] cod=%-18r prod_id=%-6s %s -> %s' % (
                    it['cod_articu'], prod.id, prev_qty, target_qty))
    except Exception as exc:
        errors += 1
        it['status'] = 'ERROR'
        it['note'] = str(exc)
        print('  [!! ERROR] fila=%s cod=%r prod_id=%s: %s' % (
            it['row'], it['cod_articu'], prod.id, exc))

sub('Resumen final')
print('  Aplicados  :', applied)
print('  Sin cambios:', unchanged)
print('  Errores    :', errors)

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
mode_tag = 'dryrun' if DRY_RUN else 'real'
csv_path = write_audit_csv('resultado_importacion_%s_%s.csv' % (mode_tag, ts), items)
print('  Reporte CSV:', csv_path)

if DRY_RUN:
    env.cr.rollback()
    print('\n>>> DRY_RUN=True: ROLLBACK ejecutado. La base NO fue modificada.')
elif errors > 0 and not ALLOW_PARTIAL:
    env.cr.rollback()
    print('\n>>> HUBO %s ERRORES y ALLOW_PARTIAL=0: ROLLBACK ejecutado. No se guardó nada.' % errors)
else:
    env.cr.commit()
    print('\n>>> DRY_RUN=False: COMMIT ejecutado exitosamente (%s productos actualizados).' % applied)
__EOF_AUDIT__
chmod +x ~/tmp/dim38_stock_inicial/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/dim38_stock_inicial:'; ls -R ~/tmp/dim38_stock_inicial | head -50

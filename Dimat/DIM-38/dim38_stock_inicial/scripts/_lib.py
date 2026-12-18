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

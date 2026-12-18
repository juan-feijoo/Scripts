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

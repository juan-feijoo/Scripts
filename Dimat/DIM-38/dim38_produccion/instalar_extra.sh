#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/dim38_produccion
mkdir -p ~/tmp/dim38_produccion/scripts && cd ~/tmp/dim38_produccion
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
chmod +x ~/tmp/dim38_produccion/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/dim38_produccion:'; ls -R ~/tmp/dim38_produccion | head -50

#!/bin/bash
mkdir -p ~/tmp/fix_tanda2
cat > ~/tmp/fix_tanda2/fix_tanda2.py <<'__EOF_T2__'
# -*- coding: utf-8 -*-
"""
TANDA 2 - DIM-38.1 (DROGUERIA DIMAT SA, Odoo 18.0+e)
  PARTE A: Unificación de lotes viejos (OdooBot 17/12) en los lotes nuevos de Pedro (18-21/12)
           - 18 pares incluidos por defecto (17 vto idéntico + B0213705 diff 1 día)
           - B1138827 ('089', diff 5 MESES: 2028-08-31 vs 2028-03-31) EXCLUIDO salvo INCLUDE_089=1
           - Pone ref=old_name en el lote de Pedro, mueve stock vía ajuste balanceado en WH/Stock
             y desreserva/rereserva WH/OUT/00040 (B1081024) y WH/OUT/00018 (B1132027).
  PARTE B: Activar tracking='lot' y cargar lote en los 7 productos tracking='none' sin ambigüedad
           - 6 con vencimiento (use_expiration_date=True + expiration_date a 12:00:00 UTC)
           - 1 sin vencimiento (63-00001: use_expiration_date=False, sin expiration_date)
           - NO incluye: CINTA PAPEL 18M, 64-00040, BOLSA DE BIOSEG (descartados por usuario)

MODO SEGURO:
  - DRY_RUN=True por defecto (ROLLBACK al final, NO modifica nada).
  - Para aplicar cambios reales:
      APPLY=1 odoo-bin shell -d $PGDATABASE --no-http --log-level=warn < ~/tmp/fix_tanda2/fix_tanda2.py
  - Para incluir también B1138827 ('089', diff 5 meses): agregar INCLUDE_089=1
"""
import csv
import datetime
import os

DRY_RUN = os.environ.get('APPLY', '') != '1'
INCLUDE_089 = os.environ.get('INCLUDE_089', '') == '1'
OUT_DIR = os.path.expanduser('~/tmp/fix_tanda2')
os.makedirs(OUT_DIR, exist_ok=True)
TS = datetime.datetime.now().strftime('%Y%m%d_%H%M%S')
LOC_ID = 8  # WH/Stock

UNIFY_PAIRS = [{'cod_arti': '9026',
  'old_id': 1608,
  'old_name': '03276029',
  'new_id': 2108,
  'new_name': '032726029',
  'exp_note': 'igual (2029-03-26)',
  'optional_089': False},
 {'cod_arti': 'B1135427',
  'old_id': 1794,
  'old_name': '0401127',
  'new_id': 2161,
  'new_name': '040',
  'exp_note': 'igual (2027-11-30)',
  'optional_089': False},
 {'cod_arti': 'B1138327',
  'old_id': 1798,
  'old_name': '0550128',
  'new_id': 2162,
  'new_name': '055',
  'exp_note': 'igual (2028-01-31)',
  'optional_089': False},
 {'cod_arti': 'B1241727',
  'old_id': 1824,
  'old_name': '0730328',
  'new_id': 2191,
  'new_name': '073',
  'exp_note': 'igual (2028-03-31)',
  'optional_089': False},
 {'cod_arti': 'B1138827',
  'old_id': 1803,
  'old_name': '0890828',
  'new_id': 2179,
  'new_name': '089',
  'exp_note': 'DIFIERE 5 MESES (2028-08-31 vs 2028-03-31)',
  'optional_089': True},
 {'cod_arti': 'B1081024',
  'old_id': 1759,
  'old_name': '1331127',
  'new_id': 2194,
  'new_name': '133',
  'exp_note': 'igual (2027-11-30) [RES 2]',
  'optional_089': False},
 {'cod_arti': 'B1139427',
  'old_id': 1806,
  'old_name': '1390228',
  'new_id': 2183,
  'new_name': '139',
  'exp_note': 'igual (2028-02-29)',
  'optional_089': False},
 {'cod_arti': 'B1132527',
  'old_id': 1781,
  'old_name': '1401027',
  'new_id': 2177,
  'new_name': '140',
  'exp_note': 'igual (2027-10-31)',
  'optional_089': False},
 {'cod_arti': 'B1240624',
  'old_id': 1819,
  'old_name': '1420228',
  'new_id': 2192,
  'new_name': '142',
  'exp_note': 'igual (2028-02-29)',
  'optional_089': False},
 {'cod_arti': 'B1132127',
  'old_id': 1777,
  'old_name': '1670528',
  'new_id': 2166,
  'new_name': '167',
  'exp_note': 'igual (2028-05-31)',
  'optional_089': False},
 {'cod_arti': 'B1131827',
  'old_id': 1772,
  'old_name': '1720228',
  'new_id': 2164,
  'new_name': '172',
  'exp_note': 'igual (2028-02-29)',
  'optional_089': False},
 {'cod_arti': 'B1134227',
  'old_id': 1793,
  'old_name': '1790628',
  'new_id': 2169,
  'new_name': '179',
  'exp_note': 'igual (2028-06-30)',
  'optional_089': False},
 {'cod_arti': 'B1131527',
  'old_id': 1770,
  'old_name': '2020928',
  'new_id': 2160,
  'new_name': '202',
  'exp_note': 'igual (2028-09-30)',
  'optional_089': False},
 {'cod_arti': 'B1131027',
  'old_id': 1764,
  'old_name': '2100328',
  'new_id': 2167,
  'new_name': '210',
  'exp_note': 'igual (2028-03-31)',
  'optional_089': False},
 {'cod_arti': 'B1131427',
  'old_id': 1768,
  'old_name': '2150928',
  'new_id': 2159,
  'new_name': '215',
  'exp_note': 'igual (2028-09-30)',
  'optional_089': False},
 {'cod_arti': 'B1130927',
  'old_id': 1762,
  'old_name': '2250628',
  'new_id': 2154,
  'new_name': '225',
  'exp_note': 'igual (2028-06-30)',
  'optional_089': False},
 {'cod_arti': 'B1132027',
  'old_id': 1775,
  'old_name': '2691028',
  'new_id': 2165,
  'new_name': '269',
  'exp_note': 'igual (2028-10-31) [RES 2]',
  'optional_089': False},
 {'cod_arti': 'B0214405',
  'old_id': 1741,
  'old_name': '5180631',
  'new_id': 2152,
  'new_name': '518',
  'exp_note': 'igual (2031-06-30)',
  'optional_089': False},
 {'cod_arti': 'B0213705',
  'old_id': 1739,
  'old_name': '7000531',
  'new_id': 2150,
  'new_name': '700',
  'exp_note': 'diff 1 día (2031-05-30 vs 2031-05-31)',
  'optional_089': False}]

TRACK_7 = [{'cod_arti': 'BAJA LENGUA', 'prod_id': 7753, 'qty': 4.0, 'name': '040821', 'ref': '.1401', 'exp': '2088-12-30'},
 {'cod_arti': 'TERMOMETRO DIGI', 'prod_id': 10652, 'qty': 5.0, 'name': '20220110', 'ref': '.2483', 'exp': '2055-12-30'},
 {'cod_arti': 'EVR6005', 'prod_id': 10117, 'qty': 1.0, 'name': '20250330', 'ref': '.7537', 'exp': '2099-12-31'},
 {'cod_arti': 'EVR6063', 'prod_id': 9962, 'qty': 4.0, 'name': '20250330', 'ref': '.7682', 'exp': '2099-12-31'},
 {'cod_arti': 'CINTA PAPEL 24M', 'prod_id': 8249, 'qty': 31.0, 'name': '202108', 'ref': '.771', 'exp': '2088-12-30'},
 {'cod_arti': '63-00001', 'prod_id': 10054, 'qty': 50.0, 'name': '1202', 'ref': '12020000', 'exp': ''},
 {'cod_arti': 'RY-RS01-01',
  'prod_id': 9180,
  'qty': 30.0,
  'name': '20260520',
  'ref': '202605200531',
  'exp': '2031-05-19'}]

print('=' * 100)
print('FIX TANDA 2 (DIM-38.1) | MODO: %s | INCLUDE_089=%s' % (
    'DRY-RUN (ROLLBACK)' if DRY_RUN else 'APPLY (COMMIT REAL!)', INCLUDE_089))
print('=' * 100)

loc = env['stock.location'].browse(LOC_ID)
assert loc.exists() and loc.complete_name == 'WH/Stock', 'Ubicación WH/Stock (id=8) no coincide: %r' % loc.complete_name

Lot = env['stock.lot'].with_context(active_test=False)
Quant = env['stock.quant']
Product = env['product.product'].with_context(active_test=False)
Move = env['stock.move']
ML = env['stock.move.line']
AM = env['account.move']
SVL = env['stock.valuation.layer'] if 'stock.valuation.layer' in env else None

am_before = AM.search_count([])
svl_before = SVL.search_count([]) if SVL is not None else 0

backup_rows = []
errors = []
skipped = []

# ===========================================================================
# PARTE A - UNIFICACIÓN DE LOTES NUEVOS DE PEDRO
# ===========================================================================
print('\n--- PARTE A: UNIFICACIÓN LOTES VIEJOS -> LOTES NUEVOS DE PEDRO ---')
unify_ok = 0

for t in UNIFY_PAIRS:
    if t['optional_089'] and not INCLUDE_089:
        print('  SKIP (seguridad) %-10s: %s (usar INCLUDE_089=1 si confirman unificar)' % (t['cod_arti'], t['exp_note']))
        skipped.append(('A', t['cod_arti'], 'EXCLUIDO_DIFF_5_MESES'))
        continue

    old_lot = Lot.browse(t['old_id'])
    new_lot = Lot.browse(t['new_id'])
    if not old_lot.exists() or not new_lot.exists():
        skipped.append(('A', t['cod_arti'], 'LOT_NO_EXISTE'))
        continue
    if old_lot.name != t['old_name'] or new_lot.name != t['new_name']:
        skipped.append(('A', t['cod_arti'], 'NAME_DISTINTO(old=%r,new=%r)' % (old_lot.name, new_lot.name)))
        continue
    if old_lot.product_id.id != new_lot.product_id.id:
        skipped.append(('A', t['cod_arti'], 'PROD_DISTINTO'))
        continue
    if new_lot.ref and new_lot.ref != t['old_name']:
        skipped.append(('A', t['cod_arti'], 'NEW_LOT_REF_YA_CARGADA(%r)' % new_lot.ref))
        continue

    prod = old_lot.product_id
    q_old = Quant.search([('product_id', '=', prod.id), ('location_id', '=', loc.id), ('lot_id', '=', old_lot.id)], limit=1)
    q_new = Quant.search([('product_id', '=', prod.id), ('location_id', '=', loc.id), ('lot_id', '=', new_lot.id)], limit=1)
    old_qty = q_old.quantity if q_old else 0.0
    new_qty_before = q_new.quantity if q_new else 0.0
    if old_qty <= 0:
        skipped.append(('A', t['cod_arti'], 'OLD_QTY_ZERO(%.2f)' % old_qty))
        continue

    # Buscar movimientos abiertos con reserva sobre old_lot
    res_mls = ML.search([
        ('lot_id', '=', old_lot.id),
        ('state', 'not in', ('done', 'cancel')),
    ])
    res_moves = res_mls.mapped('move_id')
    res_info = [(m.id, m.picking_id.name if m.picking_id else m.reference, sum(res_mls.filtered(lambda x: x.move_id == m).mapped('quantity'))) for m in res_moves]

    cat = prod.categ_id
    backup_rows.append([
        'UNIFY', t['cod_arti'], prod.id, cat.property_valuation, cat.property_cost_method,
        old_lot.id, old_lot.name, old_lot.ref or '', old_qty,
        new_lot.id, new_lot.name, new_lot.ref or '', new_qty_before,
        old_qty + new_qty_before, t['exp_note'], str(res_info),
    ])

    try:
        with env.cr.savepoint():
            # 1) Desreservar si hay move_lines reservados sobre old_lot
            if res_moves:
                res_moves._do_unreserve()
                q_old.invalidate_recordset()
                if q_old.reserved_quantity != 0:
                    raise RuntimeError('Siguen reservadas %.2f u. en old_lot#%d tras _do_unreserve' % (q_old.reserved_quantity, old_lot.id))

            # 2) Bajar old_lot a 0 y subir new_lot a (new_qty_before + old_qty)
            inv_name = 'DIM-38.1 Unificación lote %s -> %s (%s)' % (old_lot.name, new_lot.name, t['cod_arti'])
            q_old.with_context(inventory_mode=True).write({'inventory_quantity': 0.0})
            q_old.with_context(inventory_name=inv_name).action_apply_inventory()

            if not q_new:
                q_new = Quant.with_context(inventory_mode=True).create({
                    'product_id': prod.id,
                    'location_id': loc.id,
                    'lot_id': new_lot.id,
                    'inventory_quantity': new_qty_before + old_qty,
                })
            else:
                q_new.with_context(inventory_mode=True).write({'inventory_quantity': new_qty_before + old_qty})
            q_new.with_context(inventory_name=inv_name).action_apply_inventory()

            # 3) Cargar ref=old_name en el lote de Pedro
            new_lot.write({'ref': t['old_name']})

            # 4) Volver a reservar los movimientos que desreservamos
            reassign_txt = ''
            if res_moves:
                res_moves._action_assign()
                parts = []
                for m in res_moves:
                    ml_lots = [(ml.lot_id.name, ml.quantity) for ml in m.move_line_ids]
                    parts.append('%s->%s' % (m.picking_id.name if m.picking_id else m.id, ml_lots))
                reassign_txt = ' | reasignado: ' + ', '.join(parts)

            # Validar invariante de cantidad total
            old_after = old_lot.product_qty
            new_after = new_lot.product_qty
            if round(old_after + new_after, 4) != round(old_qty + new_qty_before, 4):
                raise RuntimeError('Invariante qty rota: antes=%.2f despues=%.2f' % (old_qty + new_qty_before, old_after + new_after))

            print('  [UNIFY] %-10s old#%d(%r: %.0f->%.0f) -> new#%d(%r ref=%r: %.0f->%.0f) val=%s/%s%s' % (
                t['cod_arti'], old_lot.id, old_lot.name, old_qty, old_after,
                new_lot.id, new_lot.name, new_lot.ref, new_qty_before, new_after,
                cat.property_valuation, cat.property_cost_method, reassign_txt))
            unify_ok += 1
    except Exception as e:
        errors.append(('A', t['cod_arti'], repr(e)))
        print('  ERROR [UNIFY] %s: %s' % (t['cod_arti'], e))

# ===========================================================================
# PARTE B - LOS 7 PRODUCTOS tracking='none' -> 'lot'
# ===========================================================================
print('\n--- PARTE B: 7 PRODUCTOS tracking=none -> lot ---')
track_ok = 0

for t in TRACK_7:
    prod = Product.browse(t['prod_id'])
    if not prod.exists() or prod.default_code != t['cod_arti']:
        skipped.append(('B', t['cod_arti'], 'PROD_NO_COINCIDE'))
        continue
    tmpl = prod.product_tmpl_id
    if prod.tracking != 'none':
        skipped.append(('B', t['cod_arti'], 'YA_TIENE_TRACKING(%s)' % prod.tracking))
        continue

    qs_all = Quant.search([('product_id', '=', prod.id), ('location_id.usage', '=', 'internal'), ('quantity', '!=', 0)])
    if len(qs_all) != 1 or qs_all[0].location_id.id != loc.id or qs_all[0].lot_id:
        skipped.append(('B', t['cod_arti'], 'QUANT_INESPERADO(%d)' % len(qs_all)))
        continue
    q_nolot = qs_all[0]
    if q_nolot.reserved_quantity != 0:
        skipped.append(('B', t['cod_arti'], 'TIENE_RESERVA(%.2f)' % q_nolot.reserved_quantity))
        continue
    if round(q_nolot.quantity, 4) != round(t['qty'], 4):
        skipped.append(('B', t['cod_arti'], 'QTY_DISTINTA(actual=%.2f,xls=%.2f)' % (q_nolot.quantity, t['qty'])))
        continue
    open_m = Move.search_count([('product_id', '=', prod.id), ('state', 'not in', ('done', 'cancel'))])
    if open_m:
        skipped.append(('B', t['cod_arti'], 'TIENE_MOV_ABIERTOS(%d)' % open_m))
        continue

    cat = prod.categ_id
    backup_rows.append([
        'TRACK_LOT', t['cod_arti'], prod.id, cat.property_valuation, cat.property_cost_method,
        '', '<SIN LOTE>', '', q_nolot.quantity,
        'NEW', t['name'], t['ref'], 0.0, q_nolot.quantity,
        ('exp=' + t['exp']) if t['exp'] else 'sin vencimiento', '',
    ])

    try:
        with env.cr.savepoint():
            inv_name = 'DIM-38.1 Activación tracking y carga lote %s (%s)' % (t['name'], t['cod_arti'])
            # 1) Llevar quant sin lote a 0 (permite cambiar tracking sin bloqueo ORM)
            qty_orig = q_nolot.quantity
            q_nolot.with_context(inventory_mode=True).write({'inventory_quantity': 0.0})
            q_nolot.with_context(inventory_name=inv_name).action_apply_inventory()

            # 2) Activar tracking='lot' (y use_expiration_date solo si tiene vencimiento en Excel)
            tmpl_vals = {'tracking': 'lot'}
            if 'use_expiration_date' in tmpl._fields:
                tmpl_vals['use_expiration_date'] = bool(t['exp'])
            tmpl.write(tmpl_vals)

            # 3) Crear lote (12:00:00 UTC = 09:00 ART para no correr el día por huso horario)
            lot_vals = {
                'product_id': prod.id,
                'company_id': prod.company_id.id or env.company.id,
                'name': t['name'],
                'ref': t['ref'],
            }
            if t['exp'] and 'expiration_date' in Lot._fields:
                lot_vals['expiration_date'] = t['exp'] + ' 12:00:00'
            new_lot = Lot.create(lot_vals)

            # 4) Cargar quant con el nuevo lote
            q_new = Quant.with_context(inventory_mode=True).create({
                'product_id': prod.id,
                'location_id': loc.id,
                'lot_id': new_lot.id,
                'inventory_quantity': qty_orig,
            })
            q_new.with_context(inventory_name=inv_name).action_apply_inventory()

            if round(new_lot.product_qty, 4) != round(qty_orig, 4):
                raise RuntimeError('Invariante qty rota en %s' % t['cod_arti'])

            print('  [TRACK] %-16s prod#%d -> lot#%d name=%r ref=%r exp=%s qty=%.0f use_exp=%s val=%s/%s' % (
                t['cod_arti'], prod.id, new_lot.id, new_lot.name, new_lot.ref,
                str(new_lot.expiration_date)[:10] if new_lot.expiration_date else '-',
                new_lot.product_qty, tmpl.use_expiration_date if 'use_expiration_date' in tmpl._fields else '-',
                cat.property_valuation, cat.property_cost_method))
            track_ok += 1
    except Exception as e:
        errors.append(('B', t['cod_arti'], repr(e)))
        print('  ERROR [TRACK] %s: %s' % (t['cod_arti'], e))

am_after = AM.search_count([])
svl_after = SVL.search_count([]) if SVL is not None else 0

# Guardar CSV de respaldo / plan
csv_mode = 'dryrun' if DRY_RUN else 'backup_tanda2'
csv_path = os.path.join(OUT_DIR, '%s_%s.csv' % (csv_mode, TS))
with open(csv_path, 'w', newline='', encoding='utf-8-sig') as f:
    w = csv.writer(f, delimiter=';')
    w.writerow([
        'tipo', 'cod_arti', 'prod_id', 'valuation', 'cost_method',
        'old_lot_id', 'old_name', 'old_ref', 'old_qty',
        'new_lot_id', 'new_name', 'new_ref', 'new_qty_before', 'new_qty_after',
        'nota_vto', 'reservas',
    ])
    w.writerows(backup_rows)

print('\n' + '=' * 100)
print('RESUMEN: UNIFY=%d | TRACK=%d | SKIP=%d | ERRORES=%d' % (unify_ok, track_ok, len(skipped), len(errors)))
print('Impacto contable/valuación: account.move creados=%d | stock.valuation.layer creados=%d' % (
    am_after - am_before, svl_after - svl_before))
print('CSV respaldo/plan: %s' % csv_path)
if skipped:
    print('Saltados:', skipped)
if errors:
    print('Errores:', errors)

if DRY_RUN:
    env.cr.rollback()
    print('>>> DRY-RUN finalizado: ROLLBACK ejecutado. La base NO fue modificada.')
elif errors:
    env.cr.rollback()
    print('>>> Hubo %d error(es): ROLLBACK ejecutado por seguridad.' % len(errors))
else:
    env.cr.commit()
    print('>>> APPLY finalizado: COMMIT ejecutado.')
print('=' * 100)
__EOF_T2__
md5sum ~/tmp/fix_tanda2/fix_tanda2.py

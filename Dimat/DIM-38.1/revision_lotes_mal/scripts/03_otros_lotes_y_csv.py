# -*- coding: utf-8 -*-
# 03 - Verificar otros lotes en los 188 artículos Mal + exportar CSV detallado (SOLO LECTURA)
import csv
import os
from collections import defaultdict

h('03 - VERIFICACIÓN DE ARTÍCULOS CON "Bien" Y "Mal" + EXPORTACIÓN CSV (SOLO LECTURA)')

has_exp = has_field('stock.lot', 'expiration_date')
has_ref = has_field('stock.lot', 'ref')

Lot = env['stock.lot'].with_context(active_test=False)
Product = env['product.product'].with_context(active_test=False)
Quant = env['stock.quant']

# Mapear partidas y despachos esperados por COD_ARTI en MAL
mal_by_code = defaultdict(list)
for r in MAL_ROWS:
    mal_by_code[r['cod_arti']].append(r)

mal_codes = sorted(mal_by_code.keys())
prods = Product.search([('default_code', 'in', mal_codes)])
prod_map = {}
for p in prods:
    prod_map.setdefault(p.default_code, p)
# fallback case-insensitive
for c in mal_codes:
    if c not in prod_map:
        f = Product.search([('default_code', '=ilike', c)], limit=1)
        if f:
            prod_map[c] = f

sub('Artículos que aparecen en AMBAS categorías del Excel (Bien y Mal): %d' % len(set(mal_codes) & set(BIEN_ARTICLES)))
for cod in sorted(set(mal_codes) & set(BIEN_ARTICLES)):
    p = prod_map.get(cod)
    if not p:
        print('  %s -> PRODUCTO NO ENCONTRADO EN ODOO' % cod)
        continue
    mal_names = {r['partida'] for r in mal_by_code[cod]} | {r['despacho'] for r in mal_by_code[cod] if r['despacho']}
    quants = Quant.search([('product_id', '=', p.id), ('location_id.usage', '=', 'internal'), ('quantity', '!=', 0)])
    print('\n  ART %s (prod_id=%s) - %s' % (cod, p.id, p.name))
    print('    Quants internos con saldo != 0 (%d):' % len(quants))
    for q in quants.sorted(key=lambda x: (x.lot_id.name or '')):
        ln = q.lot_id.name if q.lot_id else '<SIN LOTE>'
        lr = (q.lot_id.ref if (q.lot_id and has_ref) else '') or ''
        tag = ' <-- EN LISTA MAL' if ln in mal_names else ' (NO está en MAL -> NO TOCAR)'
        print('      lot=%-22r ref=%-20r qty=%-10.2f res=%-8.2f loc=%s%s' % (
            ln, lr, q.quantity, q.reserved_quantity, q.location_id.complete_name, tag))

# Exportar CSV detallado en OUT_DIR (si está definido) o ~/tmp/revision_lotes_mal/
out_dir = os.environ.get('OUT_DIR') or os.path.expanduser('~/tmp/revision_lotes_mal')
os.makedirs(out_dir, exist_ok=True)
csv_path = os.path.join(out_dir, 'cruce_217_filas_mal.csv')

bien_ad_set = set(BIEN_AD_PAIRS)
bien_art_set = set(BIEN_ARTICLES)
mal_by_ad = defaultdict(list)
for r in MAL_ROWS:
    if r['despacho']:
        mal_by_ad[(r['cod_arti'], r['despacho'])].append(r)

fields_csv = [
    'xls_row', 'cod_arti', 'desc_art', 'xls_partida', 'xls_despacho', 'xls_vto', 'xls_saldo',
    'art_tiene_bien', 'colision_desp_bien_xls', 'desp_dup_mal_xls',
    'odoo_prod_id', 'odoo_default_code', 'odoo_tracking',
    'estado',
    'lot_part_id', 'lot_part_name', 'lot_part_ref', 'lot_part_exp', 'lot_part_qty', 'lot_part_res', 'lot_part_ml',
    'lot_desp_id', 'lot_desp_name', 'lot_desp_ref', 'lot_desp_exp', 'lot_desp_qty', 'lot_desp_res', 'lot_desp_ml',
]

def q_stats(lot):
    if not lot:
        return ('', '', '', '', '', '', '')
    qs = Quant.search([('lot_id', '=', lot.id), ('location_id.usage', '=', 'internal')])
    qty = sum(qs.mapped('quantity'))
    res = sum(qs.mapped('reserved_quantity'))
    ml = env['stock.move.line'].search_count([('lot_id', '=', lot.id)])
    exp = str(lot.expiration_date)[:10] if (has_exp and lot.expiration_date) else ''
    ref = lot.ref if has_ref else ''
    return (lot.id, lot.name, ref or '', exp, round(qty, 4), round(res, 4), ml)

with open(csv_path, 'w', newline='', encoding='utf-8-sig') as f:
    w = csv.writer(f, delimiter=';')
    w.writerow(fields_csv)
    for r in MAL_ROWS:
        cod = r['cod_arti']
        part = r['partida']
        desp = r['despacho']
        p = prod_map.get(cod)
        lp = Lot.search([('product_id', '=', p.id), ('name', '=', part)], limit=1) if p else Lot
        ld = Lot.search([('product_id', '=', p.id), ('name', '=', desp)], limit=1) if (p and desp) else Lot
        if not p:
            est = 'PRODUCTO_NO_ENCONTRADO'
        elif not desp:
            est = 'DESP_VACIO_LOTE_OK' if lp else 'DESP_VACIO_SIN_LOTE'
        elif lp and ld:
            est = 'COLISION_PART_Y_DESP'
        elif lp:
            est = 'OK_CAMBIAR'
        elif ld:
            est = 'YA_CORREGIDO' if (has_ref and ld.ref == part) else 'SOLO_EXISTE_DESP'
        else:
            est = 'LOTE_NO_ENCONTRADO'
        row = [
            r['xls_row'], cod, r['desc_art'], part, desp, r['vto'], r['saldo'],
            'SI' if cod in bien_art_set else 'NO',
            'SI' if (desp and (cod, desp) in bien_ad_set) else 'NO',
            'SI' if (desp and len(mal_by_ad[(cod, desp)]) > 1) else 'NO',
            p.id if p else '', p.default_code if p else '', p.tracking if p else '',
            est,
        ]
        row.extend(q_stats(lp))
        row.extend(q_stats(ld))
        w.writerow(row)

sub('CSV GENERADO')
print('  Archivo:', csv_path)
print('  Filas escritas (sin header):', len(MAL_ROWS))
env.cr.rollback()

# -*- coding: utf-8 -*-
# 02 - Cruce detallado de las 217 filas "Mal" del Excel contra Odoo (SOLO LECTURA)
from collections import Counter, defaultdict

h('02 - CRUCE DE FILAS "Mal" (Saldos de Partidas.xls) CONTRA ODOO (SOLO LECTURA)')

# Detectar duplicados y solapamientos dentro del Excel
mal_by_ad = defaultdict(list)
for r in MAL_ROWS:
    if r['despacho']:
        mal_by_ad[(r['cod_arti'], r['despacho'])].append(r)
dup_ad_in_mal = {k for k, v in mal_by_ad.items() if len(v) > 1}

bien_ad_set = set(BIEN_AD_PAIRS)
bien_art_set = set(BIEN_ARTICLES)

has_exp = has_field('stock.lot', 'expiration_date')
has_ref = has_field('stock.lot', 'ref')
has_active_lot = has_field('stock.lot', 'active')

Lot = env['stock.lot'].with_context(active_test=False)
Product = env['product.product'].with_context(active_test=False)
Quant = env['stock.quant']
MoveLine = env['stock.move.line']

# Cache de productos por default_code exacto y lowercase
all_codes = sorted({r['cod_arti'] for r in MAL_ROWS})
prods_exact = Product.search([('default_code', 'in', all_codes)])
prod_by_code = defaultdict(list)
for p in prods_exact:
    prod_by_code[p.default_code].append(p)

# Buscar faltantes case-insensitive
missing_codes = [c for c in all_codes if c not in prod_by_code]
prod_by_ci = defaultdict(list)
if missing_codes:
    for c in missing_codes:
        found = Product.search([('default_code', '=ilike', c)])
        for p in found:
            prod_by_ci[c.lower()].append(p)


def lot_info_dict(lot):
    quants = Quant.search([('lot_id', '=', lot.id), ('location_id.usage', '=', 'internal')])
    qty = sum(quants.mapped('quantity'))
    res = sum(quants.mapped('reserved_quantity'))
    locs = ', '.join('%s:%.2f' % (q.location_id.complete_name, q.quantity) for q in quants if q.quantity or q.reserved_quantity)
    ml_count = MoveLine.search_count([('lot_id', '=', lot.id)])
    return {
        'id': lot.id,
        'name': lot.name,
        'ref': lot.ref if has_ref else None,
        'exp': str(lot.expiration_date)[:10] if has_exp and lot.expiration_date else '',
        'qty': qty,
        'res': res,
        'locs': locs or '-',
        'ml': ml_count,
        'company': lot.company_id.name if lot.company_id else '',
        'active': lot.active if has_active_lot else True,
    }


def fmt_lot(info):
    if not info:
        return 'NINGUNO'
    return 'lot#%s name=%r ref=%r exp=%s qty=%.2f res=%.2f ml=%d [%s]%s' % (
        info['id'], info['name'], info['ref'], info['exp'] or '-',
        info['qty'], info['res'], info['ml'], info['locs'],
        ' (INACTIVO)' if not info['active'] else '',
    )


stats = Counter()
flags_stats = Counter()
details = []

for r in MAL_ROWS:
    cod = r['cod_arti']
    part = r['partida']
    desp = r['despacho']
    prods = prod_by_code.get(cod) or prod_by_ci.get(cod.lower()) or []
    flags = []
    if cod in bien_art_set:
        flags.append('ART_CON_BIEN_Y_MAL')
    if desp and (cod, desp) in bien_ad_set:
        flags.append('COLISION_DESP_CON_BIEN_EXCEL')
    if desp and (cod, desp) in dup_ad_in_mal:
        flags.append('DESP_DUPLICADO_EN_MAL_EXCEL')
    if not desp:
        flags.append('DESPACHO_VACIO_EXCEL')

    if not prods:
        status = 'PRODUCTO_NO_ENCONTRADO'
        stats[status] += 1
        for fl in flags:
            flags_stats[fl] += 1
        details.append((r, status, flags, None, None, None, []))
        continue

    if len(prods) > 1:
        flags.append('PRODUCTO_AMBIGUO(%d)' % len(prods))

    # Usar el/los productos encontrados (por lo general 1)
    p = prods[0]
    p_ids = [x.id for x in prods]
    if p.default_code != cod:
        flags.append('CODE_CASE_DIFF(%r)' % p.default_code)
    if not p.active:
        flags.append('PRODUCTO_ARCHIVADO')
    if p.tracking != 'lot':
        flags.append('TRACKING=%s' % p.tracking)

    lots_part = Lot.search([('product_id', 'in', p_ids), ('name', '=', part)])
    lots_desp = Lot.search([('product_id', 'in', p_ids), ('name', '=', desp)]) if desp else Lot
    lots_ref_part = Lot.search([('product_id', 'in', p_ids), ('ref', '=', part)]) if has_ref else Lot
    lots_ref_desp = Lot.search([('product_id', 'in', p_ids), ('ref', '=', desp)]) if (has_ref and desp) else Lot

    # Lote parecido (por si se cargó sin punto inicial)
    part_clean = part.lstrip('.')
    lots_fuzzy = Lot
    if not lots_part and part_clean and part_clean != part:
        lots_fuzzy = Lot.search([('product_id', 'in', p_ids), ('name', '=', part_clean)])

    if len(lots_part) > 1:
        flags.append('MULTI_LOTE_PARTIDA(%d)' % len(lots_part))
    if len(lots_desp) > 1:
        flags.append('MULTI_LOTE_DESPACHO(%d)' % len(lots_desp))

    info_part = lot_info_dict(lots_part[0]) if lots_part else None
    info_desp = lot_info_dict(lots_desp[0]) if lots_desp else None
    info_fuzzy = lot_info_dict(lots_fuzzy[0]) if lots_fuzzy else None

    if not desp:
        status = 'DESP_VACIO_LOTE_ENCONTRADO' if lots_part else 'DESP_VACIO_LOTE_NO_ENCONTRADO'
    elif lots_part and lots_desp:
        status = 'ENCONTRADO_PARTIDA_Y_COLISION_DESPACHO'
    elif lots_part:
        status = 'OK_PARA_CAMBIAR_PARTIDA_A_DESPACHO'
        if info_part['ref'] and info_part['ref'] != part:
            flags.append('REF_ACTUAL_DISTINTA(%r)' % info_part['ref'])
        if info_part['qty'] != r['saldo']:
            flags.append('SALDO_DIFF(xls=%s,odoo=%.2f)' % (r['saldo'], info_part['qty']))
    elif lots_desp:
        if has_ref and lots_desp[0].ref == part:
            status = 'YA_CORREGIDO_NAME_ES_DESP_Y_REF_ES_PART'
        else:
            status = 'SOLO_EXISTE_LOTE_CON_DESPACHO'
    elif lots_ref_part:
        status = 'ENCONTRADO_POR_REF_PARTIDA'
    elif lots_ref_desp:
        status = 'ENCONTRADO_POR_REF_DESPACHO'
    elif lots_fuzzy:
        status = 'ENCONTRADO_SIN_PUNTO_INICIAL'
    else:
        status = 'LOTE_NO_ENCONTRADO'

    if info_part and info_part['res']:
        flags.append('CON_RESERVA(%.2f)' % info_part['res'])
    if info_desp and info_desp['res']:
        flags.append('DESTINO_CON_RESERVA(%.2f)' % info_desp['res'])

    stats[status] += 1
    for fl in flags:
        flags_stats[fl.split('(')[0]] += 1

    alt_info = []
    if status == 'ENCONTRADO_POR_REF_PARTIDA':
        alt_info = [lot_info_dict(l) for l in lots_ref_part[:3]]
    elif status == 'ENCONTRADO_POR_REF_DESPACHO':
        alt_info = [lot_info_dict(l) for l in lots_ref_desp[:3]]
    elif status == 'ENCONTRADO_SIN_PUNTO_INICIAL' and info_fuzzy:
        alt_info = [info_fuzzy]

    details.append((r, status, flags, p, info_part, info_desp, alt_info))

sub('RESUMEN POR ESTADO (sobre 217 filas Mal)')
for k, v in sorted(stats.items(), key=lambda x: (-x[1], x[0])):
    print('  %-45s %4d' % (k, v))

sub('RESUMEN DE ALERTAS / FLAGS')
for k, v in sorted(flags_stats.items(), key=lambda x: (-x[1], x[0])):
    print('  %-45s %4d' % (k, v))

sub('CASOS CRÍTICOS: COLISIÓN, DUPLICADO, DESPACHO VACÍO, PRODUCTO/LOTE FALTANTE')
crit_statuses = {
    'ENCONTRADO_PARTIDA_Y_COLISION_DESPACHO',
    'DESP_VACIO_LOTE_ENCONTRADO',
    'DESP_VACIO_LOTE_NO_ENCONTRADO',
    'PRODUCTO_NO_ENCONTRADO',
    'LOTE_NO_ENCONTRADO',
    'SOLO_EXISTE_LOTE_CON_DESPACHO',
    'ENCONTRADO_SIN_PUNTO_INICIAL',
    'ENCONTRADO_POR_REF_PARTIDA',
    'ENCONTRADO_POR_REF_DESPACHO',
}
for r, status, flags, p, info_part, info_desp, alt_info in details:
    if status in crit_statuses or any(f.startswith(('COLISION_', 'DESP_DUPLICADO_', 'DESPACHO_VACIO_', 'PRODUCTO_AMBIGUO', 'MULTI_LOTE_')) for f in flags):
        print('\n[L%d] %s | %s' % (r['xls_row'], status, ', '.join(flags) if flags else '-'))
        print('  XLS : cod=%r part=%r desp=%r vto=%s saldo=%s desc=%r' % (
            r['cod_arti'], r['partida'], r['despacho'], r['vto'] or '-', r['saldo'], r['desc_art']))
        print('  PROD: %s' % ('id=%s code=%r name=%r tracking=%s' % (p.id, p.default_code, p.name, p.tracking) if p else 'NO ENCONTRADO'))
        if info_part:
            print('  LOTE_PART: %s' % fmt_lot(info_part))
        if info_desp:
            print('  LOTE_DESP: %s' % fmt_lot(info_desp))
        for a in alt_info:
            print('  LOTE_ALT : %s' % fmt_lot(a))

sub('DETALLE COMPLETO DE LAS 217 FILAS "Mal"')
for r, status, flags, p, info_part, info_desp, alt_info in details:
    print('[L%d] %-38s | cod=%-16s | part=%-18s -> desp=%-15s | xls_saldo=%-8s | flags=%s' % (
        r['xls_row'], status, r['cod_arti'], r['partida'], r['despacho'], r['saldo'], ','.join(flags) or '-'))
    if info_part:
        print('        PART: %s' % fmt_lot(info_part))
    if info_desp:
        print('        DESP: %s' % fmt_lot(info_desp))
    for a in alt_info:
        print('        ALT : %s' % fmt_lot(a))

env.cr.rollback()

#!/bin/bash
mkdir -p ~/tmp/diag_10_y_19
cat > ~/tmp/diag_10_y_19/diag_10_y_19.py <<'__EOF_DIAG__'
# -*- coding: utf-8 -*-
# Diagnóstico SOLO LECTURA:
#   1) Estado actual en Odoo de los 10 productos tracking='none'
#   2) Origen (fecha/usuario/picking) de los 19 lotes nuevos sin ref (colisiones)
#   3) Estado rápido del fix 177 (lot#1555, lot#2036, lot#1722)

print('=' * 100)
print('1) CHECK RÁPIDO FIX 177')
print('=' * 100)
for l in env['stock.lot'].browse([1555, 2036, 1722]):
    print('  lot#%s %-15s name=%-15r ref=%-20r qty=%.2f' % (
        l.id, l.product_id.default_code, l.name, l.ref, l.product_qty))

print('\n' + '=' * 100)
print('2) LOS 10 PRODUCTOS tracking=none (stock, reservas, movimientos abiertos, vencimientos)')
print('=' * 100)
CODES_10 = [
    'BAJA LENGUA', 'TERMOMETRO DIGI', 'CINTA PAPEL 18M', '64-00040',
    'EVR6005', 'EVR6063', 'CINTA PAPEL 24M', 'BOLSA DE BIOSEG',
    '63-00001', 'RY-RS01-01',
]
Product = env['product.product'].with_context(active_test=False)
Quant = env['stock.quant']
ML = env['stock.move.line']
Move = env['stock.move']

for code in CODES_10:
    p = Product.search([('default_code', '=', code)], limit=1)
    if not p:
        print('  %-16s -> NO ENCONTRADO' % code)
        continue
    tmpl = p.product_tmpl_id
    qs = Quant.search([('product_id', '=', p.id), ('location_id.usage', '=', 'internal')])
    qty = sum(qs.mapped('quantity'))
    res = sum(qs.mapped('reserved_quantity'))
    open_moves = Move.search_count([
        ('product_id', '=', p.id),
        ('state', 'not in', ('done', 'cancel')),
    ])
    done_mls = ML.search_count([('product_id', '=', p.id), ('state', '=', 'done')])
    use_exp = tmpl.use_expiration_date if 'use_expiration_date' in tmpl._fields else False
    print('  %-16s prod#%d tmpl#%d track=%-5s use_exp=%-5s qty=%-8.2f res=%-6.2f open_moves=%d done_mls=%d' % (
        code, p.id, tmpl.id, p.tracking, use_exp, qty, res, open_moves, done_mls))
    for q in qs:
        if q.quantity or q.reserved_quantity:
            print('      quant#%d loc=%s lot=%s qty=%.2f res=%.2f' % (
                q.id, q.location_id.complete_name, q.lot_id.name if q.lot_id else '<SIN LOTE>',
                q.quantity, q.reserved_quantity))
    if open_moves:
        oms = Move.search([('product_id', '=', p.id), ('state', 'not in', ('done', 'cancel'))], limit=5)
        for m in oms:
            print('      OPEN move#%d state=%s qty=%.2f ref=%r pick=%s' % (
                m.id, m.state, m.product_uom_qty, m.reference, m.picking_id.name if m.picking_id else '-'))

print('\n' + '=' * 100)
print('3) ORIGEN DE LOS 19 LOTES NUEVOS SIN REF (y su par viejo)')
print('=' * 100)
PAIRS_19 = [
    ('9026', 1608, 2108),
    ('B1135427', 1794, 2161),
    ('B1138327', 1798, 2162),
    ('B1241727', 1824, 2191),
    ('B1138827', 1803, 2179),
    ('B1081024', 1759, 2194),
    ('B1139427', 1806, 2183),
    ('B1132527', 1781, 2177),
    ('B1240624', 1819, 2192),
    ('B1132127', 1777, 2166),
    ('B1131827', 1772, 2164),
    ('B1134227', 1793, 2169),
    ('B1131527', 1770, 2160),
    ('B1131027', 1764, 2167),
    ('B1131427', 1768, 2159),
    ('B1130927', 1762, 2154),
    ('B1132027', 1775, 2165),
    ('B0214405', 1741, 2152),
    ('B0213705', 1739, 2150),
]

def show_lot(lid, label):
    l = env['stock.lot'].browse(lid)
    mls = ML.search([('lot_id', '=', lid)], order='date, id')
    ml_txt = []
    for ml in mls:
        src = ml.location_id.complete_name
        dst = ml.location_dest_id.complete_name
        pk = ml.picking_id.name if ml.picking_id else (ml.reference or '-')
        orig = ml.picking_id.origin if (ml.picking_id and ml.picking_id.origin) else ''
        ml_txt.append('%s %s qty=%.2f %s->%s (%s%s)' % (
            str(ml.date)[:10], ml.state, ml.quantity, src, dst, pk, (' / ' + orig) if orig else ''))
    print('    %s lot#%d name=%-12r ref=%-10r exp=%s qty=%.2f creado=%s por=%s' % (
        label, l.id, l.name, l.ref,
        str(l.expiration_date)[:10] if l.expiration_date else '-',
        l.product_qty, str(l.create_date)[:16], l.create_uid.name))
    for t in ml_txt[:4]:
        print('         ML: %s' % t)

for code, old_id, new_id in PAIRS_19:
    print('\n  ART %s' % code)
    show_lot(old_id, 'VIEJO')
    show_lot(new_id, 'NUEVO')

env.cr.rollback()
__EOF_DIAG__
odoo-bin shell -d $PGDATABASE --no-http --log-level=warn < ~/tmp/diag_10_y_19/diag_10_y_19.py

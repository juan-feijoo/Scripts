# -*- coding: utf-8 -*-
from collections import Counter

h('03 - UNIDADES DE MEDIDA (SOLO LECTURA)')

PT = env['product.template']
activos = PT.search([('active', '=', True)])

has_rel = has_field('uom.uom', 'relative_uom_id')
has_cat = has_field('uom.uom', 'category_id')
has_uom_po = has_field('product.template', 'uom_po_id')
has_uom_ids = has_field('product.template', 'uom_ids')

print('Schema uom.uom         : relative_uom_id=%s | category_id=%s' % (has_rel, has_cat))
print('Schema product.template: uom_po_id=%s | uom_ids=%s' % (has_uom_po, has_uom_ids))

cnt_uom = Counter(p.uom_id.id for p in activos if p.uom_id)
cnt_po = Counter(p.uom_po_id.id for p in activos if p.uom_po_id) if has_uom_po else Counter()

sub('uom.uom (activas)')
uoms = env['uom.uom'].search([('active', '=', True)], order='id')
print('Total UdM activas: %s' % len(uoms))
for u in uoms:
    extra = ''
    if has_rel:
        rel_name = u.relative_uom_id.name if u.relative_uom_id else 'BASE'
        rel_fac = getattr(u, 'relative_factor', '-')
        extra += ' | rel=%s (x%s)' % (rel_name, rel_fac)
    if has_cat:
        extra += ' | cat=%s | type=%s | factor=%s' % (
            u.category_id.name if u.category_id else '-',
            getattr(u, 'uom_type', '-'),
            getattr(u, 'factor', '-'),
        )
    if has_field('uom.uom', 'factor'):
        extra += ' | factor=%s' % u.factor
    print('  id=%4s | use_uom=%4s | use_po=%4s | %-28s%s' % (
        u.id, cnt_uom.get(u.id, 0), cnt_po.get(u.id, 0), u.name, extra
    ))

sub('uom.uom (archivadas, solo resumen)')
uoms_arch = env['uom.uom'].with_context(active_test=False).search([('active', '=', False)])
print('Total UdM archivadas: %s' % len(uoms_arch))

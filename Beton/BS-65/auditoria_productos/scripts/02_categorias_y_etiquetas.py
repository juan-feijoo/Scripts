# -*- coding: utf-8 -*-
from collections import Counter

h('02 - CATEGORÍAS Y ETIQUETAS DE PRODUCTO (SOLO LECTURA)')

PT = env['product.template']
activos = PT.search([('active', '=', True)])

sub('product.category (todas)')
cnt_cat = Counter(p.categ_id.id for p in activos)
cats = env['product.category'].search([], order='complete_name')
print('Total categorías: %s' % len(cats))
for c in cats:
    print('  id=%4s | activos=%4s | parent_id=%-5s | %s' % (
        c.id, cnt_cat.get(c.id, 0), c.parent_id.id if c.parent_id else '-', c.complete_name
    ))

sub('product.tag (todas)')
if has_field('product.template', 'product_tag_ids') and 'product.tag' in env:
    cnt_tag = Counter()
    for p in activos:
        for t in p.product_tag_ids:
            cnt_tag[t.id] += 1
    tags = env['product.tag'].search([], order='name')
    print('Total etiquetas: %s' % len(tags))
    for t in tags:
        print('  id=%4s | activos=%4s | %s' % (t.id, cnt_tag.get(t.id, 0), t.name))
else:
    print('  product.tag / product_tag_ids no disponible en este modelo')

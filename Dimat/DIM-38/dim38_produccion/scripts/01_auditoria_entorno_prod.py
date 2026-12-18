# -*- coding: utf-8 -*-
# 01 - Auditoría de entorno Producción (solo lectura)
from collections import Counter
import odoo

h('01 - AUDITORÍA DE ENTORNO PRODUCCIÓN')
print('Odoo release:', odoo.release.version)
print('DB name     :', env.cr.dbname)

company = get_company()
loc = resolve_target_location(company)
print('Compañía    :', '%s (id=%s)' % (company.name, company.id))
print('Ubicación   :', ('%s (id=%s)' % (loc.complete_name, loc.id)) if loc else 'NO RESUELTA')

sub('Estado actual de stock en Odoo (verificando si está en 0)')
print('  Total stock.quant (todos)    :', env['stock.quant'].search_count([]))
if loc:
    q_loc = env['stock.quant'].search([('location_id', '=', loc.id)])
    print('  Quants en %-18s : %s (sum_qty=%.2f)' % (loc.complete_name, len(q_loc), sum(q_loc.mapped('quantity'))))
print('  Total stock.lot              :', env['stock.lot'].search_count([]))
print('  Total stock.move.line (done) :', env['stock.move.line'].search_count([('state', '=', 'done')]))

sub('Defaults resueltos para alta de productos')
defs = resolve_creation_defaults(company)
print('  Categoría por defecto :', defs['categ'].id, defs['categ'].complete_name if defs['categ'] else None)
print('  UdM por defecto       :', defs['uom'].id, defs['uom'].name if defs['uom'] else None)
print('  IVA Ventas (1/2/3)    :', {k: (v.id, v.name) if v else None for k, v in defs['sale_taxes'].items()})
print('  IVA Compras (1/2/3)   :', {k: (v.id, v.name) if v else None for k, v in defs['purch_taxes'].items()})
print('  Campo product_brand_id:', has_field('product.template', 'product_brand_id'))
print('  Campo use_expiration  :', has_field('product.template', 'use_expiration_date'))
print('  Campo lot.expiration  :', has_field('stock.lot', 'expiration_date'))

sub('Top categorías usadas actualmente en product.template')
cats = Counter(t.categ_id.complete_name for t in env['product.template'].search([], limit=1000) if t.categ_id)
for name, cnt in cats.most_common(10):
    print('  %-35s : %s' % (name, cnt))

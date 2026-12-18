# -*- coding: utf-8 -*-
# 01 - Auditoría de entorno de lotes/vencimientos (solo lectura)
import odoo

h('01 - AUDITORÍA DE ENTORNO LOTES / VENCIMIENTOS')
print('Odoo release:', odoo.release.version)
print('DB name     :', env.cr.dbname)

company = get_company()
loc = resolve_target_location(company)
print('Compañía    :', '%s (id=%s)' % (company.name, company.id))
print('Ubicación   :', ('%s (id=%s)' % (loc.complete_name, loc.id)) if loc else 'NO RESUELTA')

sub('Soporte de vencimientos (product_expiry)')
exp_mod = env['ir.module.module'].search([('name', '=', 'product_expiry')], limit=1)
print('  Módulo product_expiry state :', exp_mod.state if exp_mod else 'no encontrado')
print('  stock.lot.expiration_date   :', has_field('stock.lot', 'expiration_date'))
print('  product.template.use_exp    :', has_field('product.template', 'use_expiration_date'))
print('  stock.lot.ref               :', has_field('stock.lot', 'ref'))

sub('Lotes y quants con lote existentes en Odoo')
print('  Total stock.lot             :', env['stock.lot'].search_count([('company_id', 'in', [company.id, False])]))
if loc:
    q_lot = env['stock.quant'].search([('location_id', '=', loc.id), ('lot_id', '!=', False)])
    print('  Quants con lote en %s : %s (sum_qty=%.2f)' % (loc.complete_name, len(q_lot), sum(q_lot.mapped('quantity'))))

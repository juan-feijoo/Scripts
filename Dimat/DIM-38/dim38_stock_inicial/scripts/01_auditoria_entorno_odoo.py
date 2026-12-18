# -*- coding: utf-8 -*-
# 01 - Auditoría de entorno Odoo (solo lectura): versión, compañías, almacenes, ubicaciones, categorías y módulos.
import odoo

h('01 - AUDITORÍA DE ENTORNO ODOO')
print('Odoo release:', odoo.release.version, '| info:', odoo.release.version_info)
print('DB name     :', env.cr.dbname)
print('TASK_DIR    :', TASK_DIR)

sub('Compañías')
for c in env['res.company'].search([], order='id'):
    print('  id=%-3s name=%r currency=%s' % (c.id, c.name, c.currency_id.name))

company = get_company()
print('\nCompañía seleccionada: %s (id=%s)' % (company.name, company.id))

sub('Almacenes (stock.warehouse)')
for wh in env['stock.warehouse'].search([('company_id', 'in', [company.id, False])], order='id'):
    print('  id=%-3s code=%-6r name=%-25r lot_stock_id=%s (%s)' % (
        wh.id, wh.code, wh.name, wh.lot_stock_id.id, wh.lot_stock_id.complete_name))

sub('Ubicaciones internas (stock.location usage=internal)')
Loc = env['stock.location'].with_context(active_test=False)
for loc in Loc.search([('usage', '=', 'internal'), ('company_id', 'in', [company.id, False])], order='id'):
    quants = env['stock.quant'].search([('location_id', '=', loc.id)])
    total_qty = sum(quants.mapped('quantity'))
    print('  id=%-4s active=%-5s name=%-45r quants=%-5s sum_qty=%.2f' % (
        loc.id, loc.active, loc.complete_name, len(quants), total_qty))

target_loc = resolve_target_location(company)
print('\nUbicación destino auto-resuelta:', ('%s (id=%s)' % (target_loc.complete_name, target_loc.id)) if target_loc else 'NINGUNA (revisar)')

sub('Categorías de producto (valuación / costeo)')
for cat in env['product.category'].search([], order='id')[:30]:
    val = cat.property_valuation if has_field('product.category', 'property_valuation') else 'N/A'
    cost = cat.property_cost_method if has_field('product.category', 'property_cost_method') else 'N/A'
    print('  id=%-4s %-40r valuation=%-18s cost=%s' % (cat.id, cat.complete_name, val, cost))

sub('Resumen catálogo product.product')
Product = env['product.product'].with_context(active_test=False)
all_p = Product.search([])
act_p = all_p.filtered('active')
stor_p = act_p.filtered(lambda p: is_product_storable(p.product_tmpl_id))
lot_p = act_p.filtered(lambda p: p.tracking == 'lot')
ser_p = act_p.filtered(lambda p: p.tracking == 'serial')
no_code = act_p.filtered(lambda p: not (p.default_code or '').strip())
print('  Total (incl. archivados): %s' % len(all_p))
print('  Activos                 : %s' % len(act_p))
print('  Almacenables activos    : %s' % len(stor_p))
print('  Tracking=lot activos    : %s' % len(lot_p))
print('  Tracking=serial activos : %s' % len(ser_p))
print('  Activos sin default_code: %s' % len(no_code))

sub('Módulos instalados no Odoo S.A.')
mods = env['ir.module.module'].search([('state', '=', 'installed')])
custom_mods = [m for m in mods if 'Odoo S.A.' not in (m.author or '')]
for m in sorted(custom_mods, key=lambda x: x.name):
    print('  %-35s v=%-15s author=%r' % (m.name, m.latest_version, m.author))
if not custom_mods:
    print('  (ninguno)')

sub('Overrides sobre stock.quant (MRO custom)')
method_sources('stock.quant', ['action_apply_inventory', '_get_inventory_move_values'], only_custom=True)

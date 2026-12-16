# -*- coding: utf-8 -*-
# 04 - Listas de precios, equipos de venta, inventario, PdV y volúmenes multi-compañía

company = get_company()
h('04 - LISTAS DE PRECIOS (product.pricelist)')
if 'product.pricelist' in env:
    pls = env['product.pricelist'].with_context(active_test=False).search([], order='company_id, sequence, id')
    print('Total listas de precios: %s' % len(pls))
    for pl in pls:
        items = pl.item_ids
        comp_name = pl.company_id.name if pl.company_id else 'GLOBAL (company_id=False)'
        sub('[id=%s] %s | comp=%s | currency=%s | active=%s | items=%s' % (
            pl.id, pl.name, comp_name, pl.currency_id.name, pl.active, len(items)
        ))
        dump(pl, prefixes=[''], names=['name', 'company_id', 'currency_id', 'active', 'discount_policy', 'country_group_ids'])
        for it in items[:20]:
            print('    item[id=%s] applied_on=%s compute_price=%s fixed=%s pct=%s prod=%s categ=%s' % (
                it.id, it.applied_on, it.compute_price,
                getattr(it, 'fixed_price', None), getattr(it, 'percent_price', None),
                it.product_tmpl_id.display_name if it.product_tmpl_id else False,
                it.categ_id.display_name if it.categ_id else False,
            ))
        if len(items) > 20:
            print('    ... (%s items más)' % (len(items) - 20))
else:
    print('  (product.pricelist no disponible)')

h('04B - PLANTILLAS DE PRESUPUESTO Y EQUIPOS DE VENTA')
if 'sale.order.template' in env:
    sub('sale.order.template')
    for st in env['sale.order.template'].with_context(active_test=False).search([]):
        print('  [id=%s] comp=%s active=%s name=%s' % (
            st.id, st.company_id.name if st.company_id else 'GLOBAL', st.active, st.name
        ))

if 'crm.team' in env:
    sub('crm.team')
    for t in env['crm.team'].with_context(active_test=False).search([]):
        print('  [id=%s] comp=%s active=%s name=%s members=%s' % (
            t.id, t.company_id.name if t.company_id else 'GLOBAL', t.active, t.name, t.member_ids.mapped('login')
        ))

h('04C - INVENTARIO (almacenes, ubicaciones, tipos de operación)')
if 'stock.warehouse' in env:
    sub('stock.warehouse')
    for w in env['stock.warehouse'].with_context(active_test=False).search([], order='company_id, id'):
        dump(w, names=['name', 'code', 'company_id', 'active', 'lot_stock_id', 'view_location_id', 'reception_steps', 'delivery_steps'])
    sub('stock.picking.type de %s' % company.name)
    for pt in env['stock.picking.type'].with_context(active_test=False).search([('company_id', '=', company.id)], order='sequence, id'):
        print('  [id=%-4s] code=%-10s seq_code=%-10s active=%-5s name=%s' % (
            pt.id, pt.code, pt.sequence_code, pt.active, pt.name
        ))
else:
    print('  (stock no instalado)')

h('04D - ESTADÍSTICAS DE DATOS MAESTROS Y TRANSACCIONALES')
for model in ('product.template', 'res.partner'):
    if model not in env:
        continue
    M = env[model].with_context(active_test=False)
    tot = M.search_count([])
    shared = M.search_count([('company_id', '=', False)])
    beton_cnt = M.search_count([('company_id', '=', company.id)])
    print('  %-20s total=%-6s sin_compania=%-6s solo_%s=%-6s' % (model, tot, shared, company.name, beton_cnt))

for model in ('sale.order', 'purchase.order', 'account.move', 'account.payment', 'stock.picking'):
    if model not in env:
        continue
    M = env[model].with_context(active_test=False)
    tot = M.search_count([])
    beton_cnt = M.search_count([('company_id', '=', company.id)]) if has_field(model, 'company_id') else 'N/A'
    print('  %-20s total=%-6s en_%s=%s' % (model, tot, company.name, beton_cnt))

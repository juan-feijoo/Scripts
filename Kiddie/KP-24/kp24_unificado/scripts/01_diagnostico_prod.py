# -*- coding: utf-8 -*-
"""
================================================================================
01 - DIAGNÓSTICO INTEGRAL DE PRODUCCIÓN (SOLO LECTURA) - KP-24 UNIFICADO
================================================================================
100% SOLO LECTURA (siempre cierra con env.cr.rollback()).
Releva:
1. Entorno, compañía, monedas, tasas USD, crons de actualización automática.
2. Precisión decimal ('Product Price', etc.) + prueba en savepoint de redondeo
   de `fixed_price` USD chico (`0.005273` y `0.182819`) y conversión ARS.
3. Todas las listas de precios (activas/inactivas), reglas globales, solapamiento
   ARS/USD, dependencias `base_pricelist_id` y automatizaciones `base.automation`.
4. Punto de Venta (`pos.config`), sesiones abiertas y listas publicadas en website.
5. Código instalado de `product.pricelist` / `product.pricelist.item` y overrides
   custom (`/src/user/`, ej. `multi_pricelist`).
6. Estructura real de productos existentes (tipo, categoría, UdM, `uom_ids`,
   impuestos, valuación de inventario, stock existente).
7. Diff completo Excel `Sistema Cristian 27-10.xlsx` vs Odoo (`default_code`,
   nuevos, archivados, duplicados, solo en Odoo, conflictos de barcode,
   categorías/proveedores/impuestos faltantes).
"""
import datetime
from collections import Counter

h('01 - DIAGNÓSTICO INTEGRAL DE PRODUCCIÓN (KP-24 UNIFICADO - SOLO LECTURA)')

company = get_company(env)
Pricelist = env['product.pricelist'].with_context(active_test=False)
Item = env['product.pricelist.item'].with_context(active_test=False)
Template = env['product.template'].with_context(active_test=False)
Product = env['product.product'].with_context(active_test=False)

meta, xl_prods, xl_provs = load_excel_snapshot()
xl_by_code = {p['code']: p for p in xl_prods}

# -------------------------------------------------------------------------
# 1. ENTORNO, MONEDAS Y TASAS USD
# -------------------------------------------------------------------------
sub('1. Entorno, Monedas y Cotización USD')
print('  Base de datos     : %s' % env.cr.dbname)
print('  Compañía          : %s (ID=%s, Moneda=%s)' % (company.name, company.id, company.currency_id.name))
print('  Compañías totales : %s' % [(c.id, c.name, c.currency_id.name) for c in env['res.company'].search([])])
print('  Idiomas activos   : %s' % get_active_langs(env).mapped('code'))
print('  Snapshot Excel    : %s (generado %s)' % (meta['source_file'], meta['generated_at']))
print('  Conteos Excel     : %s' % meta['counts'])

cur_usd = env['res.currency'].with_context(active_test=False).search([('name', '=', 'USD')], limit=1)
cur_ars = company.currency_id
today = datetime.date.today()
if cur_usd:
    print('  Moneda USD        : ID=%s active=%s rounding=%s decimal_places=%s' % (
        cur_usd.id, cur_usd.active, cur_usd.rounding, g(cur_usd, 'decimal_places')
    ))
    print('  Moneda ARS        : ID=%s active=%s rounding=%s decimal_places=%s' % (
        cur_ars.id, cur_ars.active, cur_ars.rounding, g(cur_ars, 'decimal_places')
    ))
    for fname in sorted(company._fields):
        if fname.startswith('currency_'):
            print('    company.%-32s = %s' % (fname, company[fname]))
    crons = env['ir.cron'].with_context(active_test=False).search(
        ['|', ('name', 'ilike', 'currenc'), ('name', 'ilike', 'tasa')]
    )
    for c in crons:
        print('    cron id=%s %r active=%s nextcall=%s every=%s %s' % (
            c.id, c.name, c.active, c.nextcall, c.interval_number, c.interval_type
        ))
    rates = env['res.currency.rate'].search([
        ('currency_id', '=', cur_usd.id),
        ('company_id', 'in', [company.id, False]),
    ], order='name desc', limit=10)
    print('  Últimas %d tasas USD:' % len(rates))
    for r in rates:
        print('    %s cía=%s rate=%.10f company_rate=%s inverse_company_rate=%s' % (
            r.name, r.company_id.name or '-', r.rate, g(r, 'company_rate'), g(r, 'inverse_company_rate')
        ))
    rate_today = cur_usd._convert(1.0, cur_ars, company, today, round=False)
    print('  >>> 1 USD hoy (%s) = %.6f %s' % (today, rate_today, cur_ars.name))
    if abs(rate_today - 1.0) < 0.01:
        print('  [ALERTA CRÍTICA] NO HAY COTIZACIÓN USD CARGADA (1 USD = 1 ARS).')
        print('                   Los productos USD se calcularán a 1 peso por dólar hasta cargar res.currency.rate!')
else:
    print('  [ERROR CRÍTICO] No existe la moneda USD.')
    rate_today = 0.0

# -------------------------------------------------------------------------
# 2. PRECISIÓN DECIMAL Y PRUEBA REAL DE fixed_price USD + CONVERSIÓN
# -------------------------------------------------------------------------
sub('2. Precisión Decimal (Product Price) y Prueba de Redondeo USD')
if 'decimal.precision' in env:
    for dp in env['decimal.precision'].search([], order='name'):
        print('  dp %-30s = %s' % (dp.name, dp.digits))
fp_field = Item._fields.get('fixed_price')
pd_field = Item._fields.get('price_discount')
print('  product.pricelist.item.fixed_price    digits=%r _digits=%r' % (
    getattr(fp_field, 'digits', None), getattr(fp_field, '_digits', None)
))
print('  product.pricelist.item.price_discount digits=%r _digits=%r' % (
    getattr(pd_field, 'digits', None), getattr(pd_field, '_digits', None)
))
print('  product.pricelist.item tiene price_markup: %s' % has_field('product.pricelist.item', 'price_markup'))

# Prueba real en savepoint: guardar fixed_price=0.005273 y 0.182819 en lista USD temporal
if cur_usd and rate_today:
    try:
        with env.cr.savepoint():
            tmp_usd = Pricelist.create({
                'name': 'TMP_TEST_USD_DP', 'currency_id': cur_usd.id, 'company_id': company.id, 'active': True,
            })
            tmp_ars = Pricelist.create({
                'name': 'TMP_TEST_ARS_CONV', 'currency_id': cur_ars.id, 'company_id': company.id, 'active': True,
            })
            sample_t = Template.search([('default_code', '=', '2675')], limit=1) or Template.search([('sale_ok', '=', True)], limit=1)
            if sample_t:
                sample_v = sample_t.product_variant_id
                for test_val, test_margin, label in [(0.005273, 110.0, '13510-like'), (0.182819, 90.0, '2675-like')]:
                    it_u = Item.create({
                        'pricelist_id': tmp_usd.id,
                        'applied_on': '1_product',
                        'product_tmpl_id': sample_t.id,
                        'compute_price': 'fixed',
                        'fixed_price': test_val,
                    })
                    it_a = Item.create({
                        'pricelist_id': tmp_ars.id,
                        'applied_on': '1_product',
                        'product_tmpl_id': sample_t.id,
                        'compute_price': 'formula',
                        'base': 'pricelist',
                        'base_pricelist_id': tmp_usd.id,
                        'price_discount': -test_margin,
                    })
                    env.flush_all()
                    env.cr.execute('SELECT fixed_price FROM product_pricelist_item WHERE id = %s', (it_u.id,))
                    raw_sql_fp = env.cr.fetchone()[0]
                    orm_fp = it_u.fixed_price
                    calc_usd = calc_pricelist_price(tmp_usd.with_company(company), sample_v, 1.0, date=today)
                    calc_ars = calc_pricelist_price(tmp_ars.with_company(company), sample_v, 1.0, date=today)
                    exp_ars = round(test_val * rate_today * (1.0 + test_margin / 100.0), 2)
                    print('  TEST %-11s input=%.6f | SQL=%.8f | ORM=%.8f | pl_usd=%.6f | pl_ars=%.4f vs esp=%.4f' % (
                        label, test_val, raw_sql_fp, orm_fp, calc_usd, calc_ars, exp_ars
                    ))
                    it_u.unlink()
                    it_a.unlink()
            raise RuntimeError('__revert_test__')
    except RuntimeError as e:
        if str(e) != '__revert_test__':
            raise
        env.invalidate_all()

# -------------------------------------------------------------------------
# 3. LISTAS DE PRECIOS, REGLAS Y AUTOMATIZACIONES
# -------------------------------------------------------------------------
sub('3. Listas de Precios (product.pricelist)')
pls_map = resolve_kiddie_pricelists(env)
print('  %-4s | %-40s | %-4s | %-6s | %-4s | %-7s | %-6s | %s' % (
    'ID', 'Nombre (es_AR / actual)', 'Mon.', 'Activa', 'Sec.', 'Reglas', 'Glob.', 'Partners'
))
print('  ' + '-' * 105)
langs = get_active_langs(env).mapped('code')
for pl in pls_map['all']:
    es_name = pl.with_context(lang='es_AR').name if 'es_AR' in langs else pl.name
    rc = Item.search_count([('pricelist_id', '=', pl.id)])
    gc_ = Item.search_count([('pricelist_id', '=', pl.id), ('applied_on', '=', '3_global')])
    pc = len(find_partners_with_pricelist(env, pl.id))
    extra = ''
    if has_field('product.pricelist', 'website_id') and pl.website_id:
        extra += ' web=%s' % pl.website_id.name
    if has_field('product.pricelist', 'selectable') and pl.selectable:
        extra += ' selectable'
    print('  %-4s | %-40s | %-4s | %-6s | %-4s | %-7d | %-6d | %d%s' % (
        pl.id, (es_name or pl.name)[:40], pl.currency_id.name,
        'SÍ' if pl.active else 'NO', pl.sequence, rc, gc_, pc, extra
    ))

print('\n  Clasificación detectada:')
for key in ['publico_old', 'mayorista_old', 'por_unidad', 'por_bulto', 'por_volumen',
            '30_dias', 'licitacion', 'lista_5', 'lista_6', 'desglose', 'dolares']:
    rec = pls_map.get(key)
    print('    - %-15s : %s' % (
        key, ('[ID %s] %s (%s, active=%s)' % (rec.id, rec.name, rec.currency_id.name, rec.active)) if rec else '<No existe>'
    ))
for extra_key in ('dolares_extra', 'combinadas_old', 'other'):
    if pls_map[extra_key]:
        print('    - %-15s : %s' % (
            extra_key, [(p.id, p.name, p.currency_id.name, p.active) for p in pls_map[extra_key]]
        ))

# Detalle de reglas por base y tipo en listas principales
sub('3b. Composición de Reglas en Listas Detectadas')
for pl in pls_map['all']:
    items = Item.search([('pricelist_id', '=', pl.id)])
    if not items:
        continue
    c = Counter((i.applied_on, i.compute_price, g(i, 'base') if i.compute_price == 'formula' else '-') for i in items)
    print('  [ID %s] %s (%s, %d reglas): %s' % (pl.id, pl.name, pl.currency_id.name, len(items), dict(c)))
    deps = Item.search([('base', '=', 'pricelist'), ('base_pricelist_id', '=', pl.id)])
    if deps:
        dep_pls = Counter((d.pricelist_id.id, d.pricelist_id.name) for d in deps)
        print('    -> referenciada como base por: %s' % dict(dep_pls))
    if pl.currency_id.name == 'USD':
        globs = items.filtered(lambda i: i.applied_on == '3_global')
        for gl in globs:
            print('    -> GLOBAL EN USD: id=%s compute=%s base=%s fixed=%s' % (
                gl.id, gl.compute_price, g(gl, 'base'), g(gl, 'fixed_price')
            ))
        # Ver qué productos tienen regla fija hoy en Lista USD vs moneda en Excel
        usd_item_codes = set()
        ars_in_usd = []
        not_in_xl = []
        for it in items.filtered(lambda i: i.applied_on == '1_product' and i.product_tmpl_id):
            dc = normalize_code(it.product_tmpl_id.default_code)
            usd_item_codes.add(dc)
            xlp = xl_by_code.get(dc)
            if not xlp:
                not_in_xl.append((dc, (it.product_tmpl_id.name or '')[:35]))
            elif xlp['moneda'] != 'USD':
                ars_in_usd.append((dc, (it.product_tmpl_id.name or '')[:35]))
        print('    -> En Excel USD=%d | En Excel ARS (a quitar)=%d %s | No en Excel=%d %s' % (
            sum(1 for dc in usd_item_codes if dc in xl_by_code and xl_by_code[dc]['moneda'] == 'USD'),
            len(ars_in_usd), ars_in_usd[:10], len(not_in_xl), not_in_xl[:10],
        ))
        # Muestra de 5 reglas USD actuales
        for it in items.filtered(lambda i: i.applied_on == '1_product')[:5]:
            dc = normalize_code(it.product_tmpl_id.default_code)
            xlp = xl_by_code.get(dc)
            print('    -> muestra [%s] compute=%s base=%s fixed=%.6f disc=%.2f | Excel mon=%s cu_usd=%s' % (
                dc, it.compute_price, g(it, 'base'), g(it, 'fixed_price', 0.0), g(it, 'price_discount', 0.0),
                xlp['moneda'] if xlp else '?', xlp['costo_unit_usd'] if xlp else '?'
            ))

# Automatizaciones sobre product.pricelist.item
sub('3c. Automatizaciones (base.automation) sobre product.pricelist.item')
if 'base.automation' in env:
    autos = env['base.automation'].with_context(active_test=False).search([
        ('model_id.model', '=', 'product.pricelist.item')
    ])
    print('  Encontradas: %d' % len(autos))
    for a in autos:
        print('  * [ID %s] active=%s trigger=%s name=%r domain=%s' % (
            a.id, a.active, a.trigger, a.name, g(a, 'filter_domain')
        ))
else:
    print('  base_automation no instalado.')

# Uso reciente en pedidos de venta
sub('3d. Pedidos de Venta (sale.order) por Lista')
if 'sale.order' in env:
    groups = safe(env['sale.order']._read_group, [], ['pricelist_id'], ['__count'])
    for pl, cnt in groups or []:
        print('  %-45s (id=%s) -> %d pedidos' % (pl.display_name if pl else '<Ninguna>', pl.id if pl else '-', cnt))

# -------------------------------------------------------------------------
# 4. PUNTO DE VENTA (pos.config)
# -------------------------------------------------------------------------
sub('4. Punto de Venta (pos.config)')
if 'pos.config' in env:
    configs = env['pos.config'].search([])
    print('  PdVs encontrados: %d' % len(configs))
    for cfg in configs:
        open_sess = []
        if 'pos.session' in env:
            open_sess = env['pos.session'].search([
                ('config_id', '=', cfg.id),
                ('state', '!=', 'closed'),
            ]).mapped('name')
        print('  * [ID %s] %s | use_pricelist=%s | defecto=%s | disponibles=%s | sesiones_abiertas=%s' % (
            cfg.id, cfg.name, g(cfg, 'use_pricelist'),
            cfg.pricelist_id.name if has_field('pos.config', 'pricelist_id') and cfg.pricelist_id else '<Ninguna>',
            cfg.available_pricelist_ids.mapped('name') if has_field('pos.config', 'available_pricelist_ids') else [],
            open_sess or 'Ninguna',
        ))
else:
    print('  point_of_sale no instalado.')

# -------------------------------------------------------------------------
# 5. CÓDIGO INSTALADO DE PRICELIST Y OVERRIDES CUSTOM
# -------------------------------------------------------------------------
sub('5. Código Instalado de Listas de Precios (y overrides /src/user/)')
method_sources(env, 'product.pricelist', ['_get_product_price', '_compute_price_rule', '_get_applicable_rules'], only_custom=False)
method_sources(env, 'product.pricelist.item', ['_compute_base_price', '_compute_price'], only_custom=False)
if 'sale.order.line' in env:
    method_sources(env, 'sale.order.line', ['_get_pricelist_price'], only_custom=True)

# -------------------------------------------------------------------------
# 6. ESTRUCTURA DE PRODUCTOS EXISTENTES, VALUACIÓN Y STOCK
# -------------------------------------------------------------------------
sub('6. Estructura de Productos Existentes, Categorías, UdM, Impuestos y Stock')
print('  Módulos custom de producto/precio en ir.module.module:')
mods = env['ir.module.module'].search([
    ('state', '=', 'installed'),
    '|', '|', '|',
    ('name', 'ilike', 'pricelist'),
    ('name', 'ilike', 'brand'),
    ('name', 'ilike', 'kiddie'),
    ('name', 'ilike', 'multi'),
])
for m in mods:
    print('    - %s (%s)' % (m.name, m.shortdesc))

brand_fields = [fn for fn in Template._fields if 'brand' in fn.lower() or 'marca' in fn.lower()]
print('  Campos marca/brand en product.template: %s' % brand_fields)
print('  Campos UdM en product.template: %s' % [fn for fn in ('uom_id', 'uom_po_id', 'uom_ids') if fn in Template._fields])
print('  Tiene is_storable: %s | detailed_type: %s | available_in_pos: %s' % (
    has_field('product.template', 'is_storable'),
    has_field('product.template', 'detailed_type'),
    has_field('product.template', 'available_in_pos'),
))

# Categorías y valuación
Categ = env['product.category']
categs = Categ.search([], order='complete_name')
print('  Categorías en Odoo: %d' % len(categs))
val_counts = Counter()
for ct in categs:
    cm = g(ct, 'property_cost_method', 'N/A')
    vl = g(ct, 'property_valuation', 'N/A')
    val_counts[(cm, vl)] += 1
print('  Métodos costo/valuación en categorías: %s' % dict(val_counts))
for ct in categs[:10]:
    print('    - [ID %s] %s' % (ct.id, ct.complete_name))

# Muestra productos testigo
for wcode in ('2675', '37324', '83', '8704', '1051'):
    t = Template.search([('default_code', '=', wcode)], limit=1)
    if not t:
        print('  Testigo [%s]: NO existe en Odoo' % wcode)
        continue
    uoms_extra = [(u.id, u.name, g(u, 'relative_factor', g(u, 'factor_inv', '?'))) for u in t.uom_ids] if has_field('product.template', 'uom_ids') else []
    print('  Testigo [%s] ID=%s type=%s storable=%s list_price=%s std_price=%s uom=%s uom_ids=%s categ=%s taxes=%s sup_taxes=%s pos=%s qty=%s sellers=%d' % (
        wcode, t.id, t.type, g(t, 'is_storable'), t.list_price,
        t.with_company(company).standard_price, t.uom_id.name, uoms_extra,
        t.categ_id.complete_name, t.taxes_id.mapped('name'), t.supplier_taxes_id.mapped('name'),
        g(t, 'available_in_pos'), g(t, 'qty_available'), len(t.seller_ids),
    ))

# Stock existente
if has_field('product.product', 'qty_available'):
    with_stock = Product.search_count([('qty_available', '!=', 0)])
    print('  Productos con qty_available != 0: %d' % with_stock)
if 'stock.quant' in env:
    internal_quants = env['stock.quant'].search_count([
        ('location_id.usage', '=', 'internal'),
        ('quantity', '!=', 0),
    ])
    print('  stock.quant internos con qty != 0: %d' % internal_quants)

# Impuestos de venta y compra
print('\n  Impuestos IVA de venta/compra (compañía %s):' % company.name)
for tax in env['account.tax'].search([('company_id', '=', company.id), ('type_tax_use', 'in', ('sale', 'purchase'))], order='type_tax_use, amount'):
    if tax.amount in (0, 10.5, 21) or 'IVA' in (tax.name or '').upper():
        print('    [ID %s] %-8s %-6s amount=%-5s active=%s name=%r' % (
            tax.id, tax.type_tax_use, g(tax, 'tax_group_id') and tax.tax_group_id.name or '-',
            tax.amount, tax.active, tax.name
        ))

# -------------------------------------------------------------------------
# 7. DIFF COMPLETO EXCEL vs ODOO
# -------------------------------------------------------------------------
sub('7. Diff Completo: Excel vs Odoo (product.template)')
all_tmpls = Template.search([])
print('  Total product.template en Odoo (incl. archivados): %d (activos=%d, archivados=%d)' % (
    len(all_tmpls),
    sum(1 for t in all_tmpls if t.active),
    sum(1 for t in all_tmpls if not t.active),
))
by_dc = {}
dup_dc = []
no_dc = 0
multi_var = 0
for t in all_tmpls:
    if len(t.product_variant_ids) > 1:
        multi_var += 1
    dc = normalize_code(t.default_code)
    if not dc:
        no_dc += 1
        continue
    if dc in by_dc:
        dup_dc.append(dc)
    else:
        by_dc[dc] = t

# Verificar si algún código del Excel solo existe en product.product
xl_codes = set(xl_by_code.keys())
missing_in_tmpl = sorted(xl_codes - set(by_dc.keys()))
found_only_in_variant = []
if missing_in_tmpl:
    vp = Product.search([('default_code', 'in', missing_in_tmpl)])
    found_only_in_variant = [(p.default_code, p.product_tmpl_id.id, p.name) for p in vp]
    missing_in_tmpl = sorted(set(missing_in_tmpl) - {normalize_code(p.default_code) for p in vp})

archived_matches = [c for c in xl_codes if c in by_dc and not by_dc[c].active]
only_in_odoo = sorted(set(by_dc.keys()) - xl_codes)

print('  Templates sin default_code        : %d' % no_dc)
print('  Templates con >1 variante         : %d' % multi_var)
print('  default_code duplicados en Odoo   : %d %s' % (len(dup_dc), dup_dc[:15]))
print('  Excel -> YA existen en Odoo       : %d (activos=%d, archivados=%d)' % (
    len(xl_codes) - len(missing_in_tmpl) - len(found_only_in_variant),
    len(xl_codes) - len(missing_in_tmpl) - len(found_only_in_variant) - len(archived_matches),
    len(archived_matches),
))
print('  Excel -> solo en variante         : %d %s' % (len(found_only_in_variant), found_only_in_variant[:10]))
print('  Excel -> NUEVOS (faltan en Odoo)  : %d' % len(missing_in_tmpl))
if missing_in_tmpl:
    new_ars = sum(1 for c in missing_in_tmpl if xl_by_code[c]['moneda'] == 'ARS')
    new_usd = sum(1 for c in missing_in_tmpl if xl_by_code[c]['moneda'] == 'USD')
    new_d1 = sum(1 for c in missing_in_tmpl if xl_by_code[c]['desglose'] == 1)
    print('    Nuevos desglosados: ARS=%d | USD=%d | desglose=1=%d' % (new_ars, new_usd, new_d1))
    print('    Muestra (primeros 25):')
    for c in missing_in_tmpl[:25]:
        p = xl_by_code[c]
        print('      [%s] %s | d=%d ub=%s | cu_ars=%.2f cu_usd=%.4f | %s' % (
            c, p['moneda'], p['desglose'], p['ub_eff'], p['costo_unit_ars'], p['costo_unit_usd'], p['name'][:45]
        ))

if archived_matches:
    print('  Archivados que están en Excel (primeros 15): %s' % archived_matches[:15])

print('  En Odoo (con default_code) pero NO en Excel: %d' % len(only_in_odoo))
for c in only_in_odoo[:25]:
    t = by_dc[c]
    print('    [%s] ID=%s active=%s type=%s std=%.2f | %s' % (
        c, t.id, t.active, t.type, t.with_company(company).standard_price, (t.name or '')[:45]
    ))

# Costos USD actuales distintos de 0 y ARS actuales que cambian
usd_nonzero = 0
ars_diff_cost = 0
for c, p in xl_by_code.items():
    t = by_dc.get(c)
    if not t:
        continue
    cur_c = t.with_company(company).standard_price
    if p['moneda'] == 'USD':
        if abs(cur_c) > 0.001:
            usd_nonzero += 1
    else:
        if p['costo_bulto_ars'] > 0 and abs(cur_c - p['costo_unit_ars']) > max(0.05, p['costo_unit_ars'] * 0.001):
            ars_diff_cost += 1
print('\n  Impacto costos en existentes:')
print('    - USD con standard_price != 0 (pasarán a 0.0) : %d' % usd_nonzero)
print('    - ARS con standard_price != Excel (>0.1%%)     : %d' % ars_diff_cost)

# 11 productos Excel con costoreal <= 0
print('\n  Los %d productos del Excel con costoreal <= 0:' % meta['counts'].get('zero_cost', 0))
for p in xl_prods:
    if p['costo_bulto_ars'] <= 0:
        t = by_dc.get(p['code'])
        print('    [%s] en_odoo=%s std_actual=%s | %s' % (
            p['code'], bool(t), t.with_company(company).standard_price if t else '-', p['name'][:45]
        ))

# Conflictos de barcode para nuevos
existing_bcs = set(p.barcode for p in Product.search([('barcode', '!=', False)]))
new_bc_conflict = [c for c in missing_in_tmpl if xl_by_code[c]['barcode'] and xl_by_code[c]['barcode'] in existing_bcs]
print('\n  Nuevos con barcode ya usado en Odoo: %d %s' % (len(new_bc_conflict), new_bc_conflict[:15]))

# Categorías y proveedores faltantes para nuevos
categ_names = {(c.complete_name or '').strip().lower() for c in categs}
categ_leaf = {(c.name or '').strip().lower() for c in categs}
new_categs = set()
for c in missing_in_tmpl:
    p = xl_by_code[c]
    r = (p['rubro'] or '').strip().lower()
    if r and r not in categ_leaf and r not in categ_names:
        new_categs.add((p['subrubro'], p['rubro']))
print('  Rubros de nuevos sin match exacto en product.category: %d %s' % (len(new_categs), sorted(new_categs)[:10]))

Partner = env['res.partner'].with_context(active_test=False)
partners_all = Partner.search([('supplier_rank', '>', 0)])
if not partners_all:
    partners_all = Partner.search([('is_company', '=', True)])
partner_names = {(p.name or '').strip().lower() for p in partners_all}
partner_vats = {normalize_vat(p.vat) for p in partners_all if p.vat}
missing_provs = set()
for c in missing_in_tmpl:
    p = xl_by_code[c]
    pinfo = xl_provs.get(p['numprv'], {})
    vat = normalize_vat(pinfo.get('vat'))
    nm = (p['nomprv'] or pinfo.get('name') or '').strip().lower()
    if nm and nm not in ('s/proveedor', 'z') and nm not in partner_names and (not vat or vat not in partner_vats):
        missing_provs.add((p['numprv'], p['nomprv'], pinfo.get('vat', '')))
print('  Proveedores de nuevos sin match exacto en res.partner: %d %s' % (len(missing_provs), sorted(missing_provs)[:10]))

env.cr.rollback()
print('\n[OK] Diagnóstico finalizado (100% solo lectura, rollback ejecutado).')

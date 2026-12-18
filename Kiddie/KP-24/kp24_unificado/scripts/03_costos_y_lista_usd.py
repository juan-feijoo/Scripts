# -*- coding: utf-8 -*-
"""
================================================================================
03 - COSTOS (ARS / USD=0) Y LIMPIEZA DE LISTA DE PRECIOS EN DÓLARES (KP-24)
================================================================================
1. Verifica si existen productos con stock != 0 en categorías con valuación
   automatizada (`real_time`). Si existen, aborta salvo ALLOW_STOCK_REVAL=1.
2. Actualiza `standard_price` en la compañía:
   - Productos ARS (moneda != 'D'): costo unitario ARS (`costoreal / uni_bulto` si desglose=1).
     Omite los 11 productos con `costoreal <= 0` salvo INCLUDE_ZERO_COST=1.
   - Productos USD (moneda == 'D'): `standard_price = 0.0` (el costo vive en Lista USD).
3. Limpia y actualiza `Lista de Precios en Dólares (USD)`:
   - Activa la lista (`active=True`, `sequence=10`).
   - Elimina regla global (`3_global`) y reglas por categoría (si hubiera).
   - Elimina reglas de productos ARS (`moneda != 'D'`) — los productos en pesos NO
     deben aparecer en la lista USD.
   - Preserva (y reporta) reglas de productos NO presentes en el Excel.
   - Deduplica y carga/actualiza reglas fijas (`compute_price='fixed'`,
     `fixed_price = costo_unit_usd`, sin margen) para los 970 productos USD.
4. Desactiva (`active=False`) automatizaciones legacy de `lista_ars_combinada.zip`
   que copiaban reglas desde Lista USD con `price_discount=0` (evita pisar márgenes).
Soporta DRY_RUN=1 (rollback) y DRY_RUN=0 (commit).
"""

h('03 - COSTOS (ARS / USD=0) Y LISTA DE PRECIOS EN DÓLARES (KP-24 UNIFICADO)')

DRY_RUN = get_dry_run()
ALLOW_STOCK_REVAL = env_flag('ALLOW_STOCK_REVAL', '0')
INCLUDE_ZERO_COST = env_flag('INCLUDE_ZERO_COST', '0')
CHUNK_SIZE = 500

sub('Modo de Ejecución: %s' % ('DRY-RUN (Rollback)' if DRY_RUN else 'PRODUCCIÓN (Commit)'))

company = get_company(env)
Template = env['product.template'].with_company(company).with_context(active_test=False)
Product = env['product.product'].with_company(company).with_context(active_test=False)
Pricelist = env['product.pricelist'].with_company(company).with_context(active_test=False)
Item = env['product.pricelist.item'].with_company(company).with_context(active_test=False)
Currency = env['res.currency'].with_context(active_test=False)

meta, xl_prods, _ = load_excel_snapshot()
skip_codes = get_skip_codes()
xl_by_code = {p['code']: p for p in xl_prods}
cur_usd = Currency.search([('name', '=', 'USD')], limit=1)
if not cur_usd:
    raise Exception('No existe la moneda USD en Odoo.')

# Advertencia de precisión decimal (informativo; en Odoo 19 fixed_price tiene digits=None)
fp_field = Item._fields.get('fixed_price')
if 'decimal.precision' in env:
    dp_pp = env['decimal.precision'].search([('name', '=', 'Product Price')], limit=1)
    if dp_pp and dp_pp.digits < 4 and getattr(fp_field, 'digits', None) is not None:
        print('  [AVISO] decimal.precision("Product Price") = %d y fixed_price usa digits=%r.' % (
            dp_pp.digits, getattr(fp_field, 'digits', None)
        ))
    elif dp_pp and dp_pp.digits < 4:
        print('  [INFO] decimal.precision("Product Price") = %d, pero fixed_price tiene digits=None (SQL/ORM conserva 6 decimales).' % dp_pp.digits)

# Verificar cotización USD vigente
import datetime as _dt
_rate_today = cur_usd._convert(1.0, company.currency_id, company, _dt.date.today(), round=False)
print('  Cotización USD hoy (%s): 1 USD = %.6f %s' % (_dt.date.today(), _rate_today, company.currency_id.name))
if abs(_rate_today - 1.0) < 0.01:
    print('  [ALERTA CRÍTICA] NO HAY COTIZACIÓN USD CARGADA (1 USD = 1 ARS). Cargar res.currency.rate antes de operar!')

# Mapear todos los templates existentes por default_code
all_tmpls = Template.search([('default_code', '!=', False)])
tmpl_by_code = {}
multi_variant_skipped = []
for t in all_tmpls:
    dc = normalize_code(t.default_code)
    if dc in xl_by_code:
        tmpl_by_code[dc] = t

# -------------------------------------------------------------------------
# 1. GUARDIA DE VALUACIÓN DE INVENTARIO (REAL_TIME + STOCK)
# -------------------------------------------------------------------------
sub('1. Verificación de Valuación de Inventario y Stock Existente')
realtime_with_stock = []
if 'stock.quant' in env and has_field('product.category', 'property_valuation'):
    quant_tmpl_ids = set(
        q['product_id'][0] for q in env['stock.quant'].search_read(
            [('location_id.usage', '=', 'internal'), ('quantity', '!=', 0)],
            ['product_id'],
        ) if q.get('product_id')
    )
    if quant_tmpl_ids:
        stock_prods = Product.browse(list(quant_tmpl_ids))
        for sp in stock_prods:
            dc = normalize_code(sp.default_code)
            xlp = xl_by_code.get(dc)
            if not xlp:
                continue
            val_mode = sp.categ_id.with_company(company).property_valuation
            if val_mode in ('real_time', 'automated'):
                target_c = 0.0 if xlp['moneda'] == 'USD' else xlp['costo_unit_ars']
                if abs(sp.standard_price - target_c) > 0.05:
                    realtime_with_stock.append((dc, sp.standard_price, target_c, sp.categ_id.name))

print('  Productos con valuación automatizada + stock cuyo costo cambiaría: %d' % len(realtime_with_stock))
abort_run = False
if realtime_with_stock and not ALLOW_STOCK_REVAL:
    print('  [ERROR CRÍTICO] Se detectaron %d productos con stock y valuación real_time.' % len(realtime_with_stock))
    print('                  Cambiar standard_price generaría asientos contables de revaluación.')
    print('                  Muestra: %s' % realtime_with_stock[:10])
    print('                  Si es intencional, re-ejecutar con ALLOW_STOCK_REVAL=1.')
    abort_run = True

# -------------------------------------------------------------------------
# 2. ACTUALIZACIÓN DE standard_price (ARS = Excel, USD = 0.0)
# -------------------------------------------------------------------------
if not abort_run:
    sub('2. Actualización de standard_price (ARS = costo Excel | USD = 0.0)')
    ars_updated = 0
    ars_same = 0
    ars_zero_skipped = []
    usd_zeroed = 0
    usd_already_zero = 0
    missing_in_odoo = []

    processed = 0
    for p in xl_prods:
        if p['code'] in skip_codes and p['code'] not in tmpl_by_code:
            continue
        t = tmpl_by_code.get(p['code'])
        if not t:
            missing_in_odoo.append(p['code'])
            continue
        if len(t.product_variant_ids) > 1:
            multi_variant_skipped.append(p['code'])
            continue
        cur_val = float(t.standard_price or 0.0)
        if p['moneda'] == 'USD':
            if abs(cur_val) > 0.00001:
                t.write({'standard_price': 0.0})
                usd_zeroed += 1
            else:
                usd_already_zero += 1
        else:
            if p['costo_bulto_ars'] <= 0 and not INCLUDE_ZERO_COST:
                ars_zero_skipped.append((p['code'], cur_val))
                continue
            target_ars = float(p['costo_unit_ars'])
            if abs(cur_val - target_ars) > 0.00005:
                t.write({'standard_price': target_ars})
                ars_updated += 1
            else:
                ars_same += 1
        processed += 1
        if processed % 1000 == 0:
            limpiar_memoria(env)
    limpiar_memoria(env)

    print('  [OK] ARS actualizados   : %d | ya iguales: %d | costo<=0 omitidos: %d' % (
        ars_updated, ars_same, len(ars_zero_skipped)
    ))
    print('  [OK] USD puestos en 0.0 : %d | ya en 0.0: %d' % (usd_zeroed, usd_already_zero))
    if ars_zero_skipped:
        print('  [AVISO] ARS con costoreal<=0 omitidos (usar INCLUDE_ZERO_COST=1 para forzar 0): %s' % ars_zero_skipped)
    if multi_variant_skipped:
        print('  [AVISO] Templates con >1 variante omitidos (%d): %s' % (len(multi_variant_skipped), multi_variant_skipped[:10]))
    if missing_in_odoo:
        print('  [INFO] Productos Excel no encontrados en Odoo (%d) — correr primero script 02.' % len(missing_in_odoo))

# -------------------------------------------------------------------------
# 3. LIMPIEZA Y CARGA DE LISTA DE PRECIOS EN DÓLARES (USD)
# -------------------------------------------------------------------------
if not abort_run:
    sub('3. Limpieza y Carga de "%s" (SOLO productos USD, costo neto)' % NAME_DOLARES)
    pls_map = resolve_kiddie_pricelists(env)
    pl_usd = pls_map['dolares']
    if not pl_usd:
        pl_usd = Pricelist.create({
            'name': NAME_DOLARES,
            'currency_id': cur_usd.id,
            'company_id': company.id,
            'sequence': 10,
            'active': True,
        })
        set_pricelist_name_all_langs(env, pl_usd, NAME_DOLARES)
        print('  [+] Lista USD creada: [ID %s] %s' % (pl_usd.id, pl_usd.name))
    else:
        if pl_usd.currency_id.name != 'USD':
            raise Exception('La lista detectada como USD ([ID %s] %s) tiene moneda %s!' % (
                pl_usd.id, pl_usd.name, pl_usd.currency_id.name
            ))
        vals_hdr = {'sequence': 10}
        if not pl_usd.active:
            vals_hdr['active'] = True
        pl_usd.write(vals_hdr)
        print('  [*] Lista USD reutilizada y activa: [ID %s] %s' % (pl_usd.id, pl_usd.name))

    if pls_map['dolares_extra']:
        print('  [INFO] Otras listas USD detectadas (no modificadas): %s' % [
            (p.id, p.name, p.active) for p in pls_map['dolares_extra']
        ])

    # Cargar todas las reglas actuales de Lista USD
    existing_items = Item.search([('pricelist_id', '=', pl_usd.id)], order='id asc')
    to_delete_global = Item.browse()
    to_delete_categ = Item.browse()
    to_delete_ars = Item.browse()
    to_delete_dup = Item.browse()
    kept_non_excel = []
    usd_item_by_tmpl = {}

    # Re-construir mapa ID -> producto Excel (usando search_read ligero)
    tmpl_code_by_id = {t.id: normalize_code(t.default_code) for t in all_tmpls}

    for it in existing_items:
        if it.applied_on == '3_global':
            to_delete_global |= it
            continue
        if it.applied_on == '2_product_category':
            to_delete_categ |= it
            continue
        tmpl = it.product_tmpl_id or (it.product_id.product_tmpl_id if it.product_id else False)
        if not tmpl:
            kept_non_excel.append(it.id)
            continue
        dc = tmpl_code_by_id.get(tmpl.id) or normalize_code(tmpl.default_code)
        xlp = xl_by_code.get(dc)
        if not xlp:
            kept_non_excel.append((it.id, dc, tmpl.name[:35]))
            continue
        if xlp['moneda'] != 'USD':
            to_delete_ars |= it
            continue
        # Es producto USD en Excel
        if it.applied_on == '0_product_variant' and len(tmpl.product_variant_ids) == 1:
            # Eliminar regla de variante que taparía la regla de template
            to_delete_dup |= it
            continue
        if it.applied_on == '1_product' and not it.min_quantity and not it.date_start and not it.date_end:
            if tmpl.id not in usd_item_by_tmpl:
                usd_item_by_tmpl[tmpl.id] = it
            else:
                to_delete_dup |= it

    for label, rs in [
        ('globales (3_global)', to_delete_global),
        ('categoría (2_product_category)', to_delete_categ),
        ('productos ARS en Lista USD', to_delete_ars),
        ('duplicadas/variante redundante', to_delete_dup),
    ]:
        if rs:
            detail = ''
            if label == 'productos ARS en Lista USD':
                detail = ' -> %s' % [(r.product_tmpl_id.default_code, (r.product_tmpl_id.name or '')[:35]) for r in rs[:10]]
            print('  [-] Eliminando %d reglas %s%s...' % (len(rs), label, detail))
            rs.unlink()

    if kept_non_excel:
        print('  [INFO] Reglas USD de productos NO presentes en Excel preservadas (%d): %s' % (
            len(kept_non_excel), kept_non_excel[:10]
        ))

    usd_updated = 0
    usd_unchanged = 0
    usd_to_create = []
    for p in xl_prods:
        if p['moneda'] != 'USD':
            continue
        t = tmpl_by_code.get(p['code'])
        if not t or len(t.product_variant_ids) > 1:
            continue
        target_fp = float(p['costo_unit_usd'])
        target_vals = {
            'compute_price': 'fixed',
            'fixed_price': target_fp,
            'min_quantity': 0.0,
            'date_start': False,
            'date_end': False,
        }
        if has_field('product.pricelist.item', 'base'):
            target_vals['base'] = 'list_price'
        if has_field('product.pricelist.item', 'base_pricelist_id'):
            target_vals['base_pricelist_id'] = False
        if has_field('product.pricelist.item', 'price_discount'):
            target_vals['price_discount'] = 0.0
        if has_field('product.pricelist.item', 'price_surcharge'):
            target_vals['price_surcharge'] = 0.0

        ex = usd_item_by_tmpl.get(t.id)
        if ex:
            diff = (
                ex.compute_price != 'fixed'
                or abs(float(ex.fixed_price or 0.0) - target_fp) > 1e-6
                or bool(ex.min_quantity)
                or bool(ex.date_start)
                or bool(ex.date_end)
            )
            if diff:
                ex.write(target_vals)
                usd_updated += 1
            else:
                usd_unchanged += 1
        else:
            target_vals.update({
                'pricelist_id': pl_usd.id,
                'applied_on': '1_product',
                'product_tmpl_id': t.id,
            })
            usd_to_create.append(target_vals)

    for i in range(0, len(usd_to_create), CHUNK_SIZE):
        Item.create(usd_to_create[i:i + CHUNK_SIZE])
        limpiar_memoria(env)

    print('  [OK] "%s": %d creadas | %d actualizadas | %d sin cambios | total actual en BD=%d' % (
        pl_usd.name, len(usd_to_create), usd_updated, usd_unchanged,
        Item.search_count([('pricelist_id', '=', pl_usd.id)]),
    ))

# -------------------------------------------------------------------------
# 4. DESACTIVAR AUTOMATIZACIONES LEGACY DE lista_ars_combinada.zip
# -------------------------------------------------------------------------
if not abort_run and 'base.automation' in env:
    sub('4. Revisión de Automatizaciones Legacy (lista_ars_combinada)')
    autos = env['base.automation'].with_context(active_test=False).search([
        ('model_id.model', '=', 'product.pricelist.item'),
        ('active', '=', True),
    ])
    deactivated = []
    for a in autos:
        code_blob = ' '.join((srv.code or '') for srv in a.action_server_ids) if has_field('base.automation', 'action_server_ids') else ''
        nm_low = (a.name or '').lower()
        is_legacy_sync = (
            'lista combinada' in nm_low
            or 'crear_lista_ars_combinada' in code_blob
            or ('base_pricelist_id' in code_blob and 'sync_result' in code_blob)
        )
        if is_legacy_sync:
            a.write({'active': False})
            deactivated.append((a.id, a.name))
    if deactivated:
        print('  [-] Desactivadas %d automatizaciones legacy (evita pisar márgenes): %s' % (
            len(deactivated), deactivated
        ))
    else:
        print('  [OK] No se encontraron automatizaciones legacy activas.')

sub('Control Transaccional')
finish_tx(env, abort=abort_run, label='(03_costos_y_lista_usd)')

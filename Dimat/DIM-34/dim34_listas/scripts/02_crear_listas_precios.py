# -*- coding: utf-8 -*-
# 02_crear_listas_precios.py - Crea/actualiza 8 listas de proveedor y 2 listas unificadas (ARS/USD).
# Por defecto corre en DRY_RUN=True (hace rollback al final). Para aplicar cambios: DRY_RUN=0
import os
from collections import defaultdict

h('02 - CREACION DE LISTAS DE PRECIOS POR PROVEEDOR Y UNIFICADAS (DRY_RUN=%s)' % DRY_RUN)

DUP_POLICY = 'last'        # 'last' | 'max' | 'first'
INCLUDE_ARCHIVED = False   # True para incluir product.product con active=False
UNIFIED_USD_IN_ARS = True  # True: 'Lista Unificada USD' usa moneda ARS (convierte USD->ARS al vender)

data = load_listas_data()
providers = data['providers']

# 1. Validar monedas ARS y USD
currencies = {}
for cname in ('ARS', 'USD'):
    cur = env['res.currency'].with_context(active_test=False).search([('name', '=', cname)], limit=1)
    if not cur:
        raise ValueError('No se encontró la moneda %s en Odoo.' % cname)
    if not cur.active:
        print('  !! ADVERTENCIA: La moneda %s está inactiva (active=False).' % cname)
    currencies[cname] = cur

# 2. Indexar product.product por default_code
all_skus = {it['sku'] for p in providers for it in p['items']}
products = env['product.product'].with_context(active_test=False).search([('default_code', 'in', list(all_skus))])
by_code = defaultdict(list)
for prod in products:
    by_code[prod.default_code].append(prod)


def pick_product(sku):
    prods = by_code.get(sku, [])
    if not prods:
        return None, 'missing'
    active_prods = [pr for pr in prods if pr.active]
    if active_prods:
        return active_prods[0], ('dup_odoo' if len(active_prods) > 1 else 'ok')
    if INCLUDE_ARCHIVED:
        return prods[0], 'archived_included'
    return None, 'archived'


def get_or_create_pricelist(name, currency):
    pl = env['product.pricelist'].with_context(active_test=False).search([('name', '=', name)], limit=1)
    if pl:
        vals = {'currency_id': currency.id, 'active': True}
        if pl.company_id:
            vals['company_id'] = False
        pl.write(vals)
        # Limpiar reglas previas para reemplazo idempotente
        pl.item_ids.unlink()
        return pl, 'updated'
    vals = {
        'name': name,
        'currency_id': currency.id,
        'company_id': False,
        'active': True,
    }
    pl = env['product.pricelist'].create(vals)
    return pl, 'created'


report_lines = []
missing_lines = []
provider_pricelists = {}   # sheet -> pricelist
unified_candidates = {'ARS': defaultdict(list), 'USD': defaultdict(list)}  # currency -> prod_id -> [(seq, sheet, pl, margin, sku, price)]
sample_checks = []

seq_counter = 10
for p in providers:
    sheet = p['sheet']
    cur_name = p['currency']
    margin = p['margin']
    currency = currencies[cur_name]
    pl_name = pricelist_name_provider(sheet, cur_name)
    pl, action = get_or_create_pricelist(pl_name, currency)
    provider_pricelists[sheet] = pl

    # Agrupar duplicados internos del Excel
    grouped = defaultdict(list)
    no_price = []
    for it in p['items']:
        if it['price'] is None:
            no_price.append(it)
        else:
            grouped[it['sku']].append(it)

    internal_dups_diff = []
    chosen_items = {}
    for sku, rows in grouped.items():
        if len(rows) > 1:
            prices = [r['price'] for r in rows]
            if len(set(prices)) > 1:
                internal_dups_diff.append((sku, [(r['row'], r['price']) for r in rows]))
        if DUP_POLICY == 'max':
            chosen_items[sku] = max(rows, key=lambda r: r['price'])
        elif DUP_POLICY == 'first':
            chosen_items[sku] = rows[0]
        else:
            chosen_items[sku] = rows[-1]

    item_vals_list = []
    matched_count = 0
    missing_skus = []
    archived_skus = []
    dup_odoo_skus = []

    for sku, it in chosen_items.items():
        prod, status = pick_product(sku)
        if status == 'missing':
            missing_skus.append((it['row'], sku, it['price']))
            continue
        if status == 'archived':
            archived_skus.append((it['row'], sku, it['price']))
            continue
        if status == 'dup_odoo':
            dup_odoo_skus.append(sku)

        matched_count += 1
        item_vals_list.append({
            'pricelist_id': pl.id,
            'applied_on': '0_product_variant',
            'product_id': prod.id,
            'compute_price': 'fixed',
            'fixed_price': it['price'],
            'min_quantity': 0,
        })
        unified_candidates[cur_name][prod.id].append((seq_counter, sheet, pl, margin, sku, it['price'], prod))

    if item_vals_list:
        env['product.pricelist.item'].create(item_vals_list)

    if matched_count > 0:
        # Guardar 1 muestra para verificar calculo en Odoo 18
        first_vals = item_vals_list[0]
        sample_prod = env['product.product'].browse(first_vals['product_id'])
        sample_checks.append((sheet, cur_name, pl, margin, sample_prod, first_vals['fixed_price']))

    summary = (
        '[%s] (%s | recargo %.0f%%) -> %s (%s, id=%s): '
        'items_creados=%s | sin_precio=%s | dups_excel_distintos=%s | no_encontrados=%s | archivados=%s | dups_odoo=%s'
    ) % (
        sheet, cur_name, margin * 100, pl_name, action, pl.id,
        matched_count, len(no_price), len(internal_dups_diff),
        len(missing_skus), len(archived_skus), len(dup_odoo_skus)
    )
    print(summary)
    report_lines.append(summary)

    if missing_skus or archived_skus or no_price or internal_dups_diff:
        missing_lines.append('\n' + '=' * 80)
        missing_lines.append('PROVEEDOR: %s (%s) - %s' % (sheet, p['cuit'], p['razon_social']))
        missing_lines.append('=' * 80)
        if missing_skus:
            missing_lines.append('-- Productos NO encontrados en Odoo (default_code): %s' % len(missing_skus))
            for rnum, sku, price in missing_skus:
                missing_lines.append('  Fila %-5s | SKU: %-25s | Precio: %s' % (rnum, sku, price))
        if archived_skus:
            missing_lines.append('-- Productos archivados en Odoo (active=False): %s' % len(archived_skus))
            for rnum, sku, price in archived_skus:
                missing_lines.append('  Fila %-5s | SKU: %-25s | Precio: %s' % (rnum, sku, price))
        if no_price:
            missing_lines.append('-- Filas sin precio en Excel: %s' % len(no_price))
            for it in no_price:
                missing_lines.append('  Fila %-5s | SKU: %-25s' % (it['row'], it['sku']))
        if internal_dups_diff:
            missing_lines.append('-- Duplicados internos con precio distinto (se tomo %s): %s' % (DUP_POLICY, len(internal_dups_diff)))
            for sku, pairs in internal_dups_diff:
                missing_lines.append('  SKU: %-25s | ocurrencias=%s' % (sku, pairs))

    seq_counter += 10

# 3. Crear listas unificadas ARS, USD y ARS + USD
sub('Creacion de Listas Unificadas')
overlaps_log = []
for cur_name in ('ARS', 'USD'):
    uni_name = pricelist_name_unified(cur_name)
    uni_currency = currencies['ARS'] if (cur_name == 'USD' and UNIFIED_USD_IN_ARS) else currencies[cur_name]
    uni_pl, action = get_or_create_pricelist(uni_name, uni_currency)
    uni_items = []
    for prod_id, entries in unified_candidates[cur_name].items():
        if len(entries) > 1:
            overlaps_log.append((cur_name, entries[0][4], [(e[1], e[5], e[3]) for e in entries]))
        # Si hay solapamiento, tomamos la primera ocurrencia segun el orden de pestañas
        _, sheet, prov_pl, margin, sku, price, prod = entries[0]
        uni_items.append({
            'pricelist_id': uni_pl.id,
            'applied_on': '0_product_variant',
            'product_id': prod_id,
            'compute_price': 'formula',
            'base': 'pricelist',
            'base_pricelist_id': prov_pl.id,
            'price_discount': round(-margin * 100.0, 4),
            'min_quantity': 0,
        })
    if uni_items:
        env['product.pricelist.item'].create(uni_items)
    msg = '[%s] %s (moneda=%s, id=%s): %s reglas creadas' % (
        action.upper(), uni_name, uni_currency.name, uni_pl.id, len(uni_items)
    )
    print(msg)
    report_lines.append(msg)

# 3b. Lista Unificada ARS + USD (en ARS, con reglas por variante de todos los proveedores)
all_uni_name = 'Lista Unificada ARS + USD'
all_uni_pl, all_action = get_or_create_pricelist(all_uni_name, currencies['ARS'])
all_uni_items = []
seen_all_prods = set()
for cur_name in ('ARS', 'USD'):
    for prod_id, entries in unified_candidates[cur_name].items():
        if prod_id in seen_all_prods:
            continue
        seen_all_prods.add(prod_id)
        _, sheet, prov_pl, margin, sku, price, prod = entries[0]
        all_uni_items.append({
            'pricelist_id': all_uni_pl.id,
            'applied_on': '0_product_variant',
            'product_id': prod_id,
            'compute_price': 'formula',
            'base': 'pricelist',
            'base_pricelist_id': prov_pl.id,
            'price_discount': round(-margin * 100.0, 4),
            'min_quantity': 0,
        })
if all_uni_items:
    env['product.pricelist.item'].create(all_uni_items)
msg_all = '[%s] %s (moneda=ARS, id=%s): %s reglas creadas' % (
    all_action.upper(), all_uni_name, all_uni_pl.id, len(all_uni_items)
)
print(msg_all)
report_lines.append(msg_all)

if overlaps_log:
    missing_lines.append('\n' + '=' * 80)
    missing_lines.append('SOLAPAMIENTOS ENTRE PROVEEDORES EN LISTA UNIFICADA: %s' % len(overlaps_log))
    missing_lines.append('(En Odoo aplica la primera regla segun orden de pestañas)')
    missing_lines.append('=' * 80)
    for cur_name, sku, info in overlaps_log:
        missing_lines.append('  [%s] SKU %-20s -> %s' % (cur_name, sku, info))

# 4. Prueba matematica de calculo en Odoo 18
sub('Verificacion de calculo en Listas Unificadas (muestra por proveedor)')
usd_to_ars = currencies['USD']._get_conversion_rate(currencies['USD'], currencies['ARS'], env.company, env.cr.now())
print('  Tipo de cambio Odoo (1 USD -> ARS): %.4f' % usd_to_ars)
uni_pls = {
    'ARS': env['product.pricelist'].search([('name', '=', pricelist_name_unified('ARS'))], limit=1),
    'USD': env['product.pricelist'].search([('name', '=', pricelist_name_unified('USD'))], limit=1),
}
for sheet, cur_name, prov_pl, margin, prod, base_price in sample_checks:
    uni_pl = uni_pls[cur_name]
    got_prov = prov_pl._get_product_price(prod, 1.0)
    got_uni = uni_pl._get_product_price(prod, 1.0)
    got_all = all_uni_pl._get_product_price(prod, 1.0)
    factor = usd_to_ars if cur_name == 'USD' else 1.0
    expected_ars = round(base_price * (1.0 + margin) * factor, 2)
    print('  %-18s | SKU=%-12s | prov(%s)=%.2f | uni(%s)=%.2f | ARS+USD=%.2f | esperado_ARS=%.2f' % (
        sheet, prod.default_code, cur_name, got_prov, uni_pl.currency_id.name, got_uni, got_all, expected_ars
    ))

# 5. Guardar productos_no_encontrados.txt
out_paths = [os.path.join(BASE_DIR, 'productos_no_encontrados.txt')]
if OUT_DIR != BASE_DIR:
    out_paths.append(os.path.join(OUT_DIR, 'productos_no_encontrados.txt'))
for pth in out_paths:
    with open(pth, 'w', encoding='utf-8') as f:
        f.write('\n'.join(report_lines) + '\n')
        f.write('\n'.join(missing_lines) + '\n')
    print('Archivo generado:', pth)

# 6. Commit o Rollback segun DRY_RUN
if DRY_RUN:
    env.cr.rollback()
    print('\n[DRY-RUN] Rollback ejecutado. No se modifico la base de datos.')
else:
    env.cr.commit()
    print('\n[COMMIT] Listas de precios guardadas en la base de datos.')

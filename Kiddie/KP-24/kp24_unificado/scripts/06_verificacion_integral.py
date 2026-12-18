# -*- coding: utf-8 -*-
"""
================================================================================
06 - VERIFICACIÓN INTEGRAL END-TO-END (SOLO LECTURA / ROLLBACK FINAL)
================================================================================
100% SOLO LECTURA (siempre cierra con env.cr.rollback()).
Funciona tanto al final de la simulación en `SHARED_TX=1` (DRY_RUN=1) como
independientemente después del commit (DRY_RUN=0).

Audita:
1. Invariantes de separación ARS / USD:
   - Productos USD con standard_price != 0 (esperado: 0)
   - Reglas globales o productos ARS en Lista USD (esperado: 0)
   - Lista USD activa y ausente de pos.config
   - Lista Desglose archivada
2. Precisión almacenada en SQL vs Excel para fixed_price en Lista USD.
3. Barrido COMPLETO (6.944 productos) en `Por Unidad (ARS)` contra fórmula Excel
   (usando la tasa USD vigente de Odoo hoy!).
4. Tabla detallada en productos testigo ARS/USD/Desglose/Lista 6/m7=0/m1=0/chicos
   en las 7 listas ARS + Lista USD, incluyendo diagnóstico de UdM Bulto y una
   prueba de `sale.order.line` en savepoint (revertida).
"""
import datetime
from collections import Counter

h('06 - VERIFICACIÓN INTEGRAL END-TO-END (KP-24 UNIFICADO)')

company = get_company(env)
cur_ars = company.currency_id
Pricelist = env['product.pricelist'].with_company(company).with_context(active_test=False)
Item = env['product.pricelist.item'].with_company(company).with_context(active_test=False)
Template = env['product.template'].with_company(company).with_context(active_test=False)
cur_usd = env['res.currency'].with_context(active_test=False).search([('name', '=', 'USD')], limit=1)
today = datetime.date.today()

meta, xl_prods, _ = load_excel_snapshot()
skip_codes = get_skip_codes()
xl_by_code = {p['code']: p for p in xl_prods}
pls_map = resolve_kiddie_pricelists(env)

pl_unidad = pls_map['por_unidad']
pl_bulto = pls_map['por_bulto']
pl_volumen = pls_map['por_volumen']
pl_30d = pls_map['30_dias']
pl_lic = pls_map['licitacion']
pl_l5 = pls_map['lista_5']
pl_l6 = pls_map['lista_6']
pl_desg = pls_map['desglose']
pl_usd = pls_map['dolares']

rate_today = cur_usd._convert(1.0, cur_ars, company, today, round=False) if cur_usd else 0.0
print('  Base: %s | Cía: %s | Fecha: %s | 1 USD = %.6f ARS' % (
    env.cr.dbname, company.name, today, rate_today
))

env.flush_all()

# Mapear templates por código
all_tmpls = Template.search([('default_code', '!=', False)])
tmpl_by_code = {normalize_code(t.default_code): t for t in all_tmpls}

# -------------------------------------------------------------------------
# 1. AUDITORÍA DE INVARIANTES ESTRUCTURALES
# -------------------------------------------------------------------------
sub('1. Invariantes Estructurales (ARS vs USD, Desglose, PoS)')
issues = 0

missing_in_odoo = [p['code'] for p in xl_prods if p['code'] not in tmpl_by_code and p['code'] not in skip_codes]
skipped_present = [p['code'] for p in xl_prods if p['code'] not in tmpl_by_code and p['code'] in skip_codes]
usd_std_nonzero = [
    (p['code'], tmpl_by_code[p['code']].standard_price)
    for p in xl_prods
    if p['moneda'] == 'USD' and p['code'] in tmpl_by_code and abs(tmpl_by_code[p['code']].standard_price or 0.0) > 0.0001
]
ars_cost_mismatch = [
    (p['code'], tmpl_by_code[p['code']].standard_price, p['costo_unit_ars'])
    for p in xl_prods
    if p['moneda'] == 'ARS' and p['costo_bulto_ars'] > 0 and p['code'] in tmpl_by_code
    and abs((tmpl_by_code[p['code']].standard_price or 0.0) - p['costo_unit_ars']) > max(0.05, p['costo_unit_ars'] * 0.001)
]

print('  - Productos Excel omitidos intencionalmente   : %d %s' % (len(skipped_present), sorted(skipped_present)))
print('  - Productos Excel faltantes en Odoo           : %d (esperado 0)' % len(missing_in_odoo))
print('  - Productos USD con standard_price != 0       : %d (esperado 0)' % len(usd_std_nonzero))
print('  - Productos ARS con standard_price != Excel   : %d (esperado 0)' % len(ars_cost_mismatch))
if missing_in_odoo:
    issues += 1
    print('    Muestra faltantes: %s' % missing_in_odoo[:15])
if usd_std_nonzero:
    issues += 1
    print('    Muestra USD != 0: %s' % usd_std_nonzero[:10])
if ars_cost_mismatch:
    issues += 1
    print('    Muestra ARS diff: %s' % ars_cost_mismatch[:10])

if pl_usd:
    usd_items = Item.search([('pricelist_id', '=', pl_usd.id)])
    usd_globs = usd_items.filtered(lambda i: i.applied_on == '3_global')
    usd_ars_leak = []
    usd_dp_diff = []
    if usd_items:
        env.cr.execute(
            'SELECT id, fixed_price FROM product_pricelist_item WHERE pricelist_id = %s',
            (pl_usd.id,),
        )
        sql_fp = dict(env.cr.fetchall())
    else:
        sql_fp = {}

    for it in usd_items.filtered(lambda i: i.applied_on == '1_product' and i.product_tmpl_id):
        dc = normalize_code(it.product_tmpl_id.default_code)
        xlp = xl_by_code.get(dc)
        if not xlp:
            continue
        if xlp['moneda'] != 'USD':
            usd_ars_leak.append(dc)
        else:
            raw_v = float(sql_fp.get(it.id) or 0.0)
            exp_v = float(xlp['costo_unit_usd'])
            if exp_v > 0 and abs(raw_v - exp_v) / exp_v > 0.005:
                usd_dp_diff.append((dc, raw_v, exp_v))

    print('  - Lista USD [ID %s] active=%s | reglas=%d | globales=%d | ARS infiltrados=%d | diff>0.5%% SQL=%d' % (
        pl_usd.id, pl_usd.active, len(usd_items), len(usd_globs), len(usd_ars_leak), len(usd_dp_diff)
    ))
    if not pl_usd.active or usd_globs or usd_ars_leak:
        issues += 1
    if usd_dp_diff:
        print('    [AVISO] Productos USD con diff >0.5%% en SQL fixed_price: %s' % usd_dp_diff[:10])
else:
    print('  [ERROR] No se encontró Lista USD.')
    issues += 1

print('  - Lista Desglose archivada                    : %s' % (
    'SÍ [OK]' if (not pl_desg or not pl_desg.active) else 'NO (sigue activa)'
))
if pl_desg and pl_desg.active:
    issues += 1

if 'pos.config' in env:
    for cfg in env['pos.config'].search([]):
        av = cfg.available_pricelist_ids.ids if has_field('pos.config', 'available_pricelist_ids') else []
        bad_pos = []
        if pl_desg and pl_desg.id in av:
            bad_pos.append('Desglose')
        if pl_usd and pl_usd.id in av:
            bad_pos.append('Lista USD')
        print('  - PdV "%s": defecto=%s | disponibles=%s%s' % (
            cfg.name,
            cfg.pricelist_id.name if has_field('pos.config', 'pricelist_id') and cfg.pricelist_id else 'N/A',
            cfg.available_pricelist_ids.mapped('name') if has_field('pos.config', 'available_pricelist_ids') else [],
            (' [ALERTA: incluye %s]' % bad_pos) if bad_pos else ' [OK]',
        ))
        if bad_pos:
            issues += 1

# -------------------------------------------------------------------------
# 2. RESUMEN DE COMPOSICIÓN DE LAS 7 LISTAS ARS
# -------------------------------------------------------------------------
sub('2. Composición de Reglas en las 7 Listas ARS')
ars_lists = [
    ('por_unidad', pl_unidad),
    ('por_bulto', pl_bulto),
    ('por_volumen', pl_volumen),
    ('30_dias', pl_30d),
    ('licitacion', pl_lic),
    ('lista_5', pl_l5),
    ('lista_6', pl_l6),
]
for lk, pl in ars_lists:
    if not pl:
        print('  [ERROR] Falta lista %s!' % lk)
        issues += 1
        continue
    env.cr.execute(
        '''SELECT applied_on, compute_price, base, base_pricelist_id, COUNT(*)
             FROM product_pricelist_item
            WHERE pricelist_id = %s
            GROUP BY applied_on, compute_price, base, base_pricelist_id
            ORDER BY applied_on, base''',
        (pl.id,),
    )
    rows = env.cr.fetchall()
    print('  Seq %2d | [ID %-3s] %-22s | %s' % (pl.sequence, pl.id, pl.name, rows))

# -------------------------------------------------------------------------
# 3. BARRIDO COMPLETO EN "POR UNIDAD (ARS)" (6.944 PRODUCTOS)
# -------------------------------------------------------------------------
sub('3. Verificación Matemática Masiva en "Por Unidad (ARS)" (6.944 productos)')
if pl_unidad and rate_today:
    mass_ok = 0
    mass_diff = []
    for p in xl_prods:
        t = tmpl_by_code.get(p['code'])
        if not t or len(t.product_variant_ids) > 1:
            continue
        if p['moneda'] == 'ARS' and p['costo_bulto_ars'] <= 0:
            continue
        m = target_margin_for_list(p, 'por_unidad')
        if p['moneda'] == 'USD':
            exp = p['costo_unit_usd'] * rate_today * (1.0 + m / 100.0)
        else:
            exp = p['costo_unit_ars'] * (1.0 + m / 100.0)
        got = calc_pricelist_price(pl_unidad, t.product_variant_id, 1.0, date=today)
        tol = max(0.15, abs(exp) * 0.005)
        if abs(got - exp) <= tol:
            mass_ok += 1
        else:
            mass_diff.append((p['code'], p['moneda'], round(got, 4), round(exp, 4), m))
    print('  Evaluados OK: %d | Con diferencia (>0.5%%): %d' % (mass_ok, len(mass_diff)))
    if mass_diff:
        issues += 1
        for d in mass_diff[:15]:
            print('    DIFF [%s] (%s) Odoo=%.4f vs Esp=%.4f (margen=%.2f%%)' % d)

# -------------------------------------------------------------------------
# 4. TABLA DETALLADA EN TESTIGOS (ARS, USD, DESGLOSE, L6, CHICOS, NUEVOS)
# -------------------------------------------------------------------------
sub('4. Validación en Productos Testigo (Odoo vs Fórmula Excel + TC hoy)')
witness_codes = ['2675', '83', '13510', '32903', '10047', '37324', '4056', '32380', '8704', '1051', '38552']
# Agregar hasta 2 productos más recientes del Excel
newest = sorted(xl_prods, key=lambda x: x.get('fec_alta', ''), reverse=True)
for nw in newest:
    if nw['code'] not in witness_codes and nw['costo_bulto_ars'] > 0:
        witness_codes.append(nw['code'])
        if len(witness_codes) >= 13:
            break

base_uom = env.ref('uom.product_uom_unit', raise_if_not_found=False)

for code in witness_codes:
    p = xl_by_code.get(code)
    t = tmpl_by_code.get(code)
    if not p or not t:
        continue
    v = t.product_variant_id
    es_desg = p['desglose'] == 1
    print('\n  [%s] %s (%s | desg=%d ub=%g | fec_alta=%s)' % (
        code, p['name'][:52], p['moneda'], p['desglose'], p['ub_eff'], p['fec_alta']
    ))
    print('    std_price=%.4f | usd_fixed_target=%.6f | base_ars_hoy=%.4f' % (
        t.standard_price,
        p['costo_unit_usd'],
        (p['costo_unit_usd'] * rate_today) if p['moneda'] == 'USD' else p['costo_unit_ars'],
    ))
    for lk, pl in ars_lists:
        if not pl:
            continue
        m = target_margin_for_list(p, lk)
        if lk == 'lista_6' and m <= 0:
            continue
        base_ars = (p['costo_unit_usd'] * rate_today) if p['moneda'] == 'USD' else p['costo_unit_ars']
        exp = base_ars * (1.0 + m / 100.0)
        got = calc_pricelist_price(pl, v, 1.0, uom=base_uom, date=today)
        tol = max(0.15, abs(exp) * 0.005)
        st = 'OK' if abs(got - exp) <= tol else 'DIFF'
        print('    - %-12s (+%6.2f%%): Odoo=$ %11.2f | Esp=$ %11.2f -> [%s]' % (
            lk, m, got, exp, st
        ))
    # Prueba explícita de UdM Bulto en testigos con desglose
    if es_desg and has_field('product.template', 'uom_ids') and t.uom_ids and pl_bulto:
        bultos = t.uom_ids.filtered(lambda u: 'bulto' in (u.name or '').lower() or 'caja' in (u.name or '').lower() or 'pack' in (u.name or '').lower())
        if bultos:
            bu = bultos[0]
            rf = g(bu, 'relative_factor', 1.0)
            p_u = calc_pricelist_price(pl_bulto, v, 1.0, uom=base_uom, date=today)
            p_b = calc_pricelist_price(pl_bulto, v, 1.0, uom=bu, date=today)
            print('    [CHECK UdM] _get_product_price Por Bulto: base_uom=%.2f | %s(x%s)=%.2f (ratio=%.2f)' % (
                p_u, bu.name, rf, p_b, (p_b / p_u) if p_u else 0.0
            ))
            # Probar comportamiento real en sale.order.line (en savepoint)
            if 'sale.order' in env and code in ('2675', '37324'):
                partner = env['res.partner'].search([], limit=1)
                if partner:
                    try:
                        with env.cr.savepoint():
                            sol_uom_field = 'product_uom_id' if has_field('sale.order.line', 'product_uom_id') else 'product_uom'
                            so_vals = {
                                'partner_id': partner.id,
                                'pricelist_id': pl_bulto.id,
                                'order_line': [(0, 0, {
                                    'product_id': v.id,
                                    'product_uom_qty': 1.0,
                                    sol_uom_field: bu.id,
                                })],
                            }
                            so = env['sale.order'].with_company(company).create(so_vals)
                            line = so.order_line[0]
                            print('    [CHECK SO ] sale.order.line (Por Bulto, 1 %s): price_unit=%.2f | subtotal=%.2f' % (
                                bu.name, line.price_unit, line.price_subtotal
                            ))
                            raise RuntimeError('__revert_so__')
                    except RuntimeError as e:
                        if str(e) != '__revert_so__':
                            raise

# -------------------------------------------------------------------------
# 5. CIERRE SOLO LECTURA
# -------------------------------------------------------------------------
env.cr.rollback()
print('\n' + '-' * 100)
if issues == 0:
    print('[VERIFICACIÓN OK] 0 problemas estructurales detectados. (Rollback de seguridad ejecutado.)')
else:
    print('[VERIFICACIÓN CON ALERTAS] Revisar %d puntos marcados arriba. (Rollback de seguridad ejecutado.)' % issues)

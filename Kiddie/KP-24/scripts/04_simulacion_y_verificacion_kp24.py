"""
================================================================================
04 - SIMULACIÓN DE VENTAS Y VERIFICACIÓN INTEGRAL KP-24
================================================================================
Script 100% SOLO LECTURA (termina siempre con env.cr.rollback()).
Funciona tanto ANTES del commit (proyectando en memoria los casos testigo) como
DESPUÉS del commit (auditando los valores reales persistidos en la base):
- Verifica productos CON desglose (ej. Cartulina Chambril [2675], Goma [37324], [710]):
    * Por Unidad  (1 Unidad)   = Costo Unitario * (1 + Margen ex Desglose)
    * Por Bulto   (1 Bulto xN) = Costo Unitario * (1 + Margen ex Público)   * N
    * Por Volumen (1 Bulto xN) = Costo Unitario * (1 + Margen ex Mayorista) * N
- Verifica productos SIN desglose (ej. Bolígrafo, [1051], [38552]):
    * Por Unidad  = Costo * (1 + Margen ex Público)
    * Por Bulto   = Costo * (1 + Margen ex Mayorista)
    * Por Volumen = Costo * (1 + Margen ex Mayorista)
- Verifica estado de Desglose (archivada) y configuración de Punto de Venta.
"""

h('04 - SIMULACIÓN DE VENTAS Y VERIFICACIÓN INTEGRAL KP-24')

Pricelist = env['product.pricelist']
PricelistItem = env['product.pricelist.item']
Template = env['product.template']

desglose_data = get_desglose_payload()
pls_map = resolve_kiddie_pricelists(env)

base_uom = env.ref('uom.product_uom_unit', raise_if_not_found=False)
if not base_uom:
    base_uom = env['uom.uom'].search([('name', 'in', ['Units', 'Unidades', 'Unit(s)'])], limit=1)

already_migrated = bool(
    pls_map['por_unidad']
    and pls_map['por_bulto']
    and pls_map['por_volumen']
    and not pls_map['publico_old']
    and not pls_map['mayorista_old']
)

sub('1. Estado Detectado: %s' % (
    'VERIFICACIÓN POST-COMMIT (Datos reales en BD)'
    if already_migrated
    else 'SIMULACIÓN EN MEMORIA PRE-COMMIT (Con rollback final)'
))

# Seleccionar productos testigo (CON desglose y SIN desglose)
boligrafo = Template.search([
    ('name', 'ilike', 'BOLIGRAFO'),
    ('default_code', '!=', False),
    ('default_code', 'not in', list(desglose_data.keys())),
], limit=1)

witness_con_desglose = ['2675', '37324', '710']
witness_sin_desglose = ['1051', '38552']
if boligrafo and boligrafo.default_code not in witness_sin_desglose:
    witness_sin_desglose.insert(0, boligrafo.default_code)

all_witness_codes = witness_con_desglose + witness_sin_desglose
witness_tmpls = {
    t.default_code: t
    for t in Template.search([('default_code', 'in', all_witness_codes)])
}


def read_rule_discount(pl, tmpl_id):
    if not pl:
        return None
    it = PricelistItem.search([
        ('pricelist_id', '=', pl.id),
        ('applied_on', '=', '1_product'),
        ('product_tmpl_id', '=', tmpl_id),
    ], limit=1)
    if not it or it.compute_price != 'formula' or it.base != 'standard_price':
        return None
    return it.price_discount


expected_margins = {}

if already_migrated:
    pl_unidad = pls_map['por_unidad']
    pl_bulto = pls_map['por_bulto']
    pl_volumen = pls_map['por_volumen']
    pl_desg = pls_map['desglose']

    for code, tmpl in witness_tmpls.items():
        if code in desglose_data:
            _, ub, _, m_pub_fb, m_may_fb, m_des_fb = desglose_data[code]
            d_des = read_rule_discount(pl_desg, tmpl.id)
            if d_des is not None and not (ub > 1 and d_des > 0):
                exp_u = -d_des
            else:
                exp_u = m_des_fb if m_des_fb > 0 else m_pub_fb
            d_bul = read_rule_discount(pl_bulto, tmpl.id)
            d_vol = read_rule_discount(pl_volumen, tmpl.id)
            exp_b = -d_bul if d_bul is not None else m_pub_fb
            exp_v = -d_vol if d_vol is not None else m_may_fb
        else:
            d_uni = read_rule_discount(pl_unidad, tmpl.id)
            d_bul = read_rule_discount(pl_bulto, tmpl.id)
            exp_u = -d_uni if d_uni is not None else 0.0
            exp_b = -d_bul if d_bul is not None else 0.0
            exp_v = exp_b
        expected_margins[code] = (exp_u, exp_b, exp_v)
else:
    # Simular en memoria exactamente la transformación de 02 sobre los productos testigo
    pl_unidad = pls_map['por_unidad'] or pls_map['publico_old']
    pl_bulto = pls_map['por_bulto'] or pls_map['mayorista_old']
    pl_desg = pls_map['desglose']
    pl_volumen = pls_map['por_volumen'] or Pricelist.create({
        'name': NAME_POR_VOLUMEN,
        'currency_id': pl_unidad.currency_id.id,
        'company_id': pl_unidad.company_id.id or env.company.id,
        'sequence': 3,
    })

    for code, tmpl in witness_tmpls.items():
        d_pub = read_rule_discount(pl_unidad, tmpl.id)
        d_may = read_rule_discount(pl_bulto, tmpl.id)
        d_des = read_rule_discount(pl_desg, tmpl.id)

        if code in desglose_data:
            _, ub, _, m_pub_fb, m_may_fb, m_des_fb = desglose_data[code]
            m_pub = -d_pub if d_pub is not None else m_pub_fb
            m_may = -d_may if d_may is not None else m_may_fb
            if d_des is not None and not (ub > 1 and d_des > 0):
                m_des = -d_des
            else:
                m_des = m_des_fb if m_des_fb > 0 else m_pub_fb
            exp_u, exp_b, exp_v = m_des, m_pub, m_may
        else:
            m_pub = -d_pub if d_pub is not None else 0.0
            m_may = -d_may if d_may is not None else 0.0
            exp_u, exp_b, exp_v = m_pub, m_may, m_may

        expected_margins[code] = (exp_u, exp_b, exp_v)

        for pl_t, m_val in [(pl_unidad, exp_u), (pl_bulto, exp_b), (pl_volumen, exp_v)]:
            it = PricelistItem.search([
                ('pricelist_id', '=', pl_t.id),
                ('applied_on', '=', '1_product'),
                ('product_tmpl_id', '=', tmpl.id),
            ], limit=1)
            vals = {
                'pricelist_id': pl_t.id,
                'applied_on': '1_product',
                'product_tmpl_id': tmpl.id,
                'compute_price': 'formula',
                'base': 'standard_price',
                'price_discount': round(-float(m_val), 4),
            }
            if it:
                it.write(vals)
            else:
                PricelistItem.create(vals)

# -------------------------------------------------------------------------
# 2. EJECUCIÓN DE PRUEBAS DE PRECIO EN MOTOR ODOO
# -------------------------------------------------------------------------
sub('2. Validación Matemática en Motor de Listas de Odoo')

resumen_tabla = []
errores_detectados = 0

for code in all_witness_codes:
    tmpl = witness_tmpls.get(code)
    if not tmpl:
        continue

    es_desg = code in desglose_data
    exp_u, exp_b, exp_v = expected_margins[code]
    variant = tmpl.product_variant_id
    costo = tmpl.standard_price

    uom_bulto_rec = base_uom
    factor_bulto = 1.0
    if 'uom_ids' in tmpl._fields and tmpl.uom_ids:
        bultos = tmpl.uom_ids.filtered(
            lambda u: 'bulto' in u.name.lower() or 'caja' in u.name.lower() or 'pack' in u.name.lower()
        )
        if bultos:
            uom_bulto_rec = bultos[0]
            factor_bulto = getattr(uom_bulto_rec, 'relative_factor', 1.0) or 1.0

    # Evaluar en Odoo
    calc_u = calc_pricelist_price(pl_unidad, variant, 1.0, uom=base_uom)
    calc_b = calc_pricelist_price(pl_bulto, variant, 1.0, uom=uom_bulto_rec if es_desg else base_uom)
    calc_v = calc_pricelist_price(pl_volumen, variant, 1.0, uom=uom_bulto_rec if es_desg else base_uom)

    mult_bv = factor_bulto if es_desg else 1.0
    teo_u = round(costo * (1.0 + exp_u / 100.0), 2)
    teo_b = round(costo * (1.0 + exp_b / 100.0) * mult_bv, 2)
    teo_v = round(costo * (1.0 + exp_v / 100.0) * mult_bv, 2)

    ok_u = abs(calc_u - teo_u) <= 0.10
    ok_b = abs(calc_b - teo_b) <= 0.10
    ok_v = abs(calc_v - teo_v) <= 0.10
    all_ok = ok_u and ok_b and ok_v
    if not all_ok:
        errores_detectados += 1

    uom_bv_label = uom_bulto_rec.name if es_desg else (base_uom.name if base_uom else 'Unidades')

    print('\n  [%s] %s (%s)' % (code, tmpl.name[:50], 'CON DESGLOSE' if es_desg else 'SIN DESGLOSE'))
    print('    Costo unitario base: $ %.4f' % costo)
    print('    - Por Unidad  (+%6.2f%% | %-12s): Odoo=$ %10.2f vs Esperado=$ %10.2f -> %s' % (
        exp_u, base_uom.name if base_uom else 'Unidades', calc_u, teo_u, '[OK]' if ok_u else '[DIFF]'
    ))
    print('    - Por Bulto   (+%6.2f%% | %-12s): Odoo=$ %10.2f vs Esperado=$ %10.2f -> %s' % (
        exp_b, uom_bv_label, calc_b, teo_b, '[OK]' if ok_b else '[DIFF]'
    ))
    print('    - Por Volumen (+%6.2f%% | %-12s): Odoo=$ %10.2f vs Esperado=$ %10.2f -> %s' % (
        exp_v, uom_bv_label, calc_v, teo_v, '[OK]' if ok_v else '[DIFF]'
    ))

    resumen_tabla.append((
        code,
        'DESGLOSE' if es_desg else 'ESTÁNDAR',
        '+%.1f%% ($%.2f)' % (exp_u, calc_u),
        '+%.1f%% ($%.2f)' % (exp_b, calc_b),
        '+%.1f%% ($%.2f)' % (exp_v, calc_v),
        '[OK]' if all_ok else '[REVISAR]',
    ))

# -------------------------------------------------------------------------
# 3. TABLA RESUMEN Y ESTADO DE ARCHIVADO / PdV
# -------------------------------------------------------------------------
sub('3. Tabla Resumen de Verificación')
print('  %-8s | %-10s | %-20s | %-22s | %-22s | %-8s' % (
    'Código', 'Tipo', 'Por Unidad (1 u.)', 'Por Bulto', 'Por Volumen', 'Estado'
))
print('  ' + '-' * 102)
for row in resumen_tabla:
    print('  %-8s | %-10s | %-20s | %-22s | %-22s | %-8s' % row)

if already_migrated:
    sub('4. Auditoría Post-Commit de Listas y Punto de Venta')
    desg_rec = pls_map['desglose']
    print('  - Lista Desglose archivada : %s' % (
        'SÍ [OK]' if (not desg_rec or not desg_rec.active) else 'NO (Sigue activa - revisar script 03)'
    ))
    if 'pos.config' in env:
        for cfg in env['pos.config'].search([]):
            avail_names = cfg.available_pricelist_ids.mapped('name') if has_field('pos.config', 'available_pricelist_ids') else []
            print('  - PdV "%s": Defecto="%s" | Disponibles=%s' % (
                cfg.name,
                cfg.pricelist_id.name if has_field('pos.config', 'pricelist_id') and cfg.pricelist_id else 'N/A',
                avail_names,
            ))

env.cr.rollback()
print('\n[VERIFICACIÓN COMPLETADA] Rollback de seguridad ejecutado | Discrepancias: %d' % errores_detectados)

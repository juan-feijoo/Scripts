"""
================================================================================
01 - DIAGNÓSTICO DE LISTAS DE PRECIOS ACTUALES, DESGLOSE Y PUNTO DE VENTA (KP-24)
================================================================================
Script 100% SOLO LECTURA. Releva:
1. Listas de precios activas e inactivas, orden, cantidad de reglas y clientes asignados.
2. Estado de Punto de Venta (pos.config y sesiones abiertas).
3. Verificación de normalización de costos (KP-13) sobre los 969 productos con desglose.
4. Comparativa ANTES vs PROYECCIÓN KP-24 en productos testigo (CON y SIN desglose).
"""

h('01 - DIAGNÓSTICO DE LISTAS DE PRECIOS, DESGLOSE Y PUNTO DE VENTA (KP-24)')

Pricelist = env['product.pricelist']
PricelistItem = env['product.pricelist.item']
Template = env['product.template']
Partner = env['res.partner']

sub('1. Información del Entorno')
print('  Base de datos : %s' % env.cr.dbname)
print('  Compañía      : %s (ID: %s, Moneda: %s)' % (
    env.company.name, env.company.id, env.company.currency_id.name
))
print('  Idiomas act.  : %s' % get_active_langs(env).mapped('code'))

# -------------------------------------------------------------------------
# 2. RELEVAMIENTO DE TODAS LAS LISTAS DE PRECIOS
# -------------------------------------------------------------------------
sub('2. Relevamiento de Listas de Precios (product.pricelist)')
pls_map = resolve_kiddie_pricelists(env)
all_pls = pls_map['all']

print('  %-4s | %-38s | %-6s | %-8s | %-8s | %-10s' % (
    'ID', 'Nombre (es_AR / actual)', 'Moneda', 'Activa', 'Sec.', 'Reglas'
))
print('  ' + '-' * 88)
for pl in all_pls:
    es_name = pl.with_context(lang='es_AR').name if 'es_AR' in get_active_langs(env).mapped('code') else pl.name
    rule_count = PricelistItem.search_count([('pricelist_id', '=', pl.id)])
    print('  %-4s | %-38s | %-6s | %-8s | %-8s | %-10d' % (
        pl.id, (es_name or pl.name)[:38], pl.currency_id.name,
        'SÍ' if pl.active else 'NO', pl.sequence, rule_count
    ))

print('\n  Clasificación detectada para KP-24:')
for key in ['publico_old', 'mayorista_old', 'desglose', 'por_unidad', 'por_bulto', 'por_volumen',
            '30_dias', 'licitacion', 'lista_5', 'lista_6', 'dolares']:
    rec = pls_map.get(key)
    print('    - %-15s : %s' % (
        key, ('[ID %s] %s (active=%s)' % (rec.id, rec.name, rec.active)) if rec else '<No existe aún>'
    ))

# Clientes que apuntan a Desglose (si existe)
if pls_map['desglose']:
    partners_desg = find_partners_with_pricelist(env, pls_map['desglose'].id)
    print('\n  Contactos con lista Desglose asignada actualmente: %d' % len(partners_desg))

# -------------------------------------------------------------------------
# 3. RELEVAMIENTO DE PUNTO DE VENTA (pos.config)
# -------------------------------------------------------------------------
sub('3. Relevamiento de Punto de Venta (pos.config)')
if 'pos.config' in env:
    PosConfig = env['pos.config']
    configs = PosConfig.search([])
    print('  Puntos de Venta activos encontrados: %d' % len(configs))
    for cfg in configs:
        def_pl = cfg.pricelist_id.name if has_field('pos.config', 'pricelist_id') and cfg.pricelist_id else '<Ninguna>'
        use_pl = cfg.use_pricelist if has_field('pos.config', 'use_pricelist') else 'N/A'
        avail = cfg.available_pricelist_ids.mapped('name') if has_field('pos.config', 'available_pricelist_ids') else []
        open_sess = []
        if 'pos.session' in env:
            open_sess = env['pos.session'].search([
                ('config_id', '=', cfg.id),
                ('state', '!=', 'closed')
            ]).mapped('name')
        print('  * [ID %s] %s' % (cfg.id, cfg.name))
        print('      use_pricelist           : %s' % use_pl)
        print('      pricelist_id (defecto)  : %s' % def_pl)
        print('      available_pricelist_ids : %s' % avail)
        print('      Sesiones abiertas       : %s' % (open_sess if open_sess else 'Ninguna (libre para editar)'))
else:
    print('  [INFO] El módulo point_of_sale no está instalado en esta base.')

# -------------------------------------------------------------------------
# 4. AUDITORÍA DE LOS 969 PRODUCTOS CON DESGLOSE (PRE-REQUISITO KP-13)
# -------------------------------------------------------------------------
sub('4. Auditoría de los 969 Productos con Desglose (KP-13 -> KP-24)')
desglose_data = get_desglose_payload()

prods_db = Template.search_read(
    [('default_code', 'in', list(desglose_data.keys()))],
    ['id', 'default_code', 'name', 'standard_price']
)
prod_by_code = {p['default_code']: p for p in prods_db}

costo_unitario_ok = 0
costo_aun_bulto = 0
costo_otro = 0
margen_menor_pub = []

for code, meta in desglose_data.items():
    costo_bulto, ub, costo_unit, m_pub, m_may, m_des = meta
    if 0 < m_des < m_pub:
        margen_menor_pub.append((code, m_pub, m_may, m_des))
    p = prod_by_code.get(code)
    if not p:
        continue
    curr_cost = p['standard_price']
    if ub > 1:
        if abs(curr_cost - costo_bulto) < 0.05 and abs(costo_bulto - costo_unit) > 0.1:
            costo_aun_bulto += 1
        elif abs(curr_cost - costo_unit) < 0.05:
            costo_unitario_ok += 1
        else:
            costo_otro += 1
    else:
        costo_unitario_ok += 1

print('  Productos con desglose en payload KP-13 : %d' % len(desglose_data))
print('  Productos encontrados en Odoo           : %d' % len(prod_by_code))
print('  - Con costo unitario normalizado (OK)   : %d' % costo_unitario_ok)
print('  - Con costo de bulto sin dividir        : %d' % costo_aun_bulto)
print('  - Con costo modificado posteriormente   : %d' % costo_otro)

if costo_aun_bulto > 50:
    print('\n  [ALERTA] Se detectaron %d productos cuyo standard_price aún almacena el costo de BULTO.' % costo_aun_bulto)
    print('           Ejecutar primero KP-13 (costos_desglose) antes de persistir KP-24.')

if margen_menor_pub:
    print('\n  [NOTA FUNCIONAL] %d productos en el legado tenían 0 < margen_desglose < margen_publico:' % len(margen_menor_pub))
    for c_code, mp, mm, md in margen_menor_pub[:10]:
        print('    - Código %-8s : Público=%.2f%% | Mayorista=%.2f%% | Desglose=%.2f%%' % (c_code, mp, mm, md))

# -------------------------------------------------------------------------
# 5. COMPARATIVA EN PRODUCTOS TESTIGO (CHAMBRIL vs BOLÍGRAFO)
# -------------------------------------------------------------------------
sub('5. Vista Previa de Mapeo KP-24 en Productos Testigo')

pl_pub_src = pls_map['por_unidad'] or pls_map['publico_old']
pl_may_src = pls_map['por_bulto'] or pls_map['mayorista_old']
pl_des_src = pls_map['desglose']

def get_item_margin_str(pl, tmpl_id):
    if not pl:
        return 'N/A'
    it = PricelistItem.search([('pricelist_id', '=', pl.id), ('product_tmpl_id', '=', tmpl_id)], limit=1)
    if not it:
        return '<sin regla>'
    if it.compute_price == 'formula':
        return '%+.2f%%' % (-it.price_discount)
    if it.compute_price == 'fixed':
        return 'Fijo $%.2f' % it.fixed_price
    return '%s' % it.compute_price

# Buscar un bolígrafo real sin desglose como testigo
boligrafo = Template.search([
    ('name', 'ilike', 'BOLIGRAFO'),
    ('default_code', '!=', False),
    ('default_code', 'not in', list(desglose_data.keys())),
], limit=1)

witness_codes = ['2675', '37324', '710', '1051', '38552']
if boligrafo and boligrafo.default_code not in witness_codes:
    witness_codes.insert(3, boligrafo.default_code)

for w_code in witness_codes:
    tmpl = Template.search([('default_code', '=', w_code)], limit=1)
    if not tmpl:
        continue
    es_desg = w_code in desglose_data
    m_pub_str = get_item_margin_str(pl_pub_src, tmpl.id)
    m_may_str = get_item_margin_str(pl_may_src, tmpl.id)
    m_des_str = get_item_margin_str(pl_des_src, tmpl.id) if es_desg else '-'
    print('\n  * [%s] %s (%s)' % (w_code, tmpl.name[:52], 'CON DESGLOSE' if es_desg else 'SIN DESGLOSE'))
    print('      Costo actual (standard_price): $ %.4f | UdM Base: %s' % (tmpl.standard_price, tmpl.uom_id.name))
    print('      Reglas actuales  -> Lista 1: %-12s | Lista 2: %-12s | Desglose: %-12s' % (
        m_pub_str, m_may_str, m_des_str
    ))
    if not pls_map['por_volumen']:
        if es_desg:
            print('      Proyección KP-24 -> Por Unidad: %-10s | Por Bulto: %-10s | Por Volumen: %-10s' % (
                m_des_str, m_pub_str, m_may_str
            ))
        else:
            print('      Proyección KP-24 -> Por Unidad: %-10s | Por Bulto: %-10s | Por Volumen: %-10s' % (
                m_pub_str, m_may_str, m_may_str
            ))

env.cr.rollback()
print('\n[OK] Diagnóstico finalizado (solo lectura, rollback ejecutado).')

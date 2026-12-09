"""
================================================================================
02 - REESTRUCTURACIÓN DE LISTAS: POR UNIDAD, POR BULTO Y POR VOLUMEN (KP-24)
================================================================================
Ejecuta la transformación acordada de listas de precios en Odoo:
1. Productos CON desglose (969 ítems):
   - Por Unidad (ARS)  = margen ex Desglose (fallback ex Público si margen7 <= 0)
   - Por Bulto (ARS)   = margen ex Público
   - Por Volumen (ARS) = margen ex Mayorista
2. Productos SIN desglose (resto del catálogo):
   - Por Unidad (ARS)  = margen ex Público
   - Por Bulto (ARS)   = margen ex Mayorista
   - Por Volumen (ARS) = margen ex Mayorista
3. Ciclo de vida (preservando IDs en contactos, cotizaciones y PoS):
   - Renombra 'Público (ARS)'   -> 'Por Unidad (ARS)'  (sequence=1)
   - Renombra 'Mayorista (ARS)' -> 'Por Bulto (ARS)'   (sequence=2)
   - Crea     'Por Volumen (ARS)'                      (sequence=3)
   - Ordena 30 Días (4), Licitación (5), Lista 5 (6), Lista 6 (7)
4. 100% Idempotente: si ya fue ejecutado previamente, no vuelve a rotar márgenes.
   Soporta DRY_RUN=1 (simulación con rollback) y DRY_RUN=0 (commit).
"""

h('02 - REESTRUCTURACIÓN DE LISTAS: POR UNIDAD, POR BULTO Y POR VOLUMEN (KP-24)')

DRY_RUN = get_dry_run()
FORCE_MIGRATE = os.environ.get('FORCE_MIGRATE', '0').strip().lower() in ('1', 'true', 'yes')
CHUNK_SIZE = 500

sub('Modo de Ejecución: %s' % ('DRY-RUN (Simulación / Rollback)' if DRY_RUN else 'PRODUCCIÓN (PERSISTENTE / COMMIT)'))

Pricelist = env['product.pricelist']
PricelistItem = env['product.pricelist.item']
Template = env['product.template']

desglose_data = get_desglose_payload()
pls_map = resolve_kiddie_pricelists(env)

# -------------------------------------------------------------------------
# 1. VALIDACIÓN DE ESTADO E IDEMPOTENCIA
# -------------------------------------------------------------------------
sub('1. Detección de Estado Actual e Idempotencia')

pl_publico_old = pls_map['publico_old']
pl_mayorista_old = pls_map['mayorista_old']
pl_desglose = pls_map['desglose']
pl_por_unidad = pls_map['por_unidad']
pl_por_bulto = pls_map['por_bulto']
pl_por_volumen = pls_map['por_volumen']

volumen_rules_count = PricelistItem.search_count([('pricelist_id', '=', pl_por_volumen.id)]) if pl_por_volumen else 0

already_migrated = bool(
    pl_por_unidad
    and pl_por_bulto
    and pl_por_volumen
    and volumen_rules_count > 0
    and not pl_publico_old
    and not pl_mayorista_old
)

# Verificar pre-requisito KP-13 (costos unitarios normalizados)
prods_all = Template.search_read([('default_code', '!=', False)], ['id', 'default_code', 'standard_price'])
prod_by_code = {p['default_code']: p for p in prods_all}
del prods_all
limpiar_memoria(env)

costo_bulto_pendiente = 0
for code, meta in desglose_data.items():
    costo_bulto, ub, costo_unit, _, _, _ = meta
    p = prod_by_code.get(code)
    if p and ub > 1 and abs(p['standard_price'] - costo_bulto) < 0.05 and abs(costo_bulto - costo_unit) > 0.1:
        costo_bulto_pendiente += 1

abort_run = False
if costo_bulto_pendiente > 50 and not FORCE_MIGRATE:
    print('[ERROR CRÍTICO] Hay %d productos con desglose cuyo standard_price aún tiene costo de BULTO.' % costo_bulto_pendiente)
    print('                Ejecutar primero KP-13 (costos_desglose) o forzar con FORCE_MIGRATE=1.')
    abort_run = True

# Campos copiables de product.pricelist.item
COPY_FIELDS = [
    f for f in [
        'applied_on', 'product_tmpl_id', 'product_id', 'categ_id',
        'min_quantity', 'date_start', 'date_end',
        'compute_price', 'fixed_price', 'percent_price',
        'base', 'base_pricelist_id',
        'price_discount', 'price_surcharge', 'price_round',
        'price_min_margin', 'price_max_margin',
    ] if f in PricelistItem._fields
]


def normalize_m2o(val):
    if isinstance(val, (list, tuple)):
        return val[0] if val else False
    return val or False


def snapshot_pricelist_items(pl):
    """Devuelve lista completa de dicts limpios y mapa {product_tmpl_id: dict} para reglas simples de producto."""
    if not pl:
        return [], {}
    rows = PricelistItem.search_read([('pricelist_id', '=', pl.id)], COPY_FIELDS, order='id asc')
    all_clean = []
    by_tmpl = {}
    for r in rows:
        clean = {}
        for k in COPY_FIELDS:
            val = r.get(k)
            if k in ('product_tmpl_id', 'product_id', 'categ_id', 'base_pricelist_id'):
                val = normalize_m2o(val)
            clean[k] = val
        all_clean.append(clean)
        if clean.get('applied_on') == '1_product' and clean.get('product_tmpl_id') and not clean.get('min_quantity'):
            # Conservar la primera regla base del template
            by_tmpl.setdefault(clean['product_tmpl_id'], dict(clean))
    return all_clean, by_tmpl


def make_formula_rule(margin_pct):
    vals = {
        'applied_on': '1_product',
        'compute_price': 'formula',
        'base': 'standard_price',
        'price_discount': round(-float(margin_pct), 4),
        'price_surcharge': 0.0,
        'price_round': 0.0,
        'price_min_margin': 0.0,
        'price_max_margin': 0.0,
    }
    return {k: v for k, v in vals.items() if k in PricelistItem._fields}


def rules_differ(existing_rec, target_vals):
    if existing_rec.compute_price != target_vals.get('compute_price'):
        return True
    if target_vals.get('compute_price') == 'formula':
        if existing_rec.base != target_vals.get('base'):
            return True
        if abs((existing_rec.price_discount or 0.0) - (target_vals.get('price_discount') or 0.0)) > 0.0005:
            return True
        if abs((existing_rec.price_surcharge or 0.0) - (target_vals.get('price_surcharge') or 0.0)) > 0.0005:
            return True
    elif target_vals.get('compute_price') == 'fixed':
        if abs((existing_rec.fixed_price or 0.0) - (target_vals.get('fixed_price') or 0.0)) > 0.005:
            return True
    elif target_vals.get('compute_price') == 'percentage':
        if abs((existing_rec.percent_price or 0.0) - (target_vals.get('percent_price') or 0.0)) > 0.0005:
            return True
    return False


if not abort_run:
    if already_migrated:
        print('[IDEMPOTENCIA] Las listas "%s", "%s" y "%s" (%d reglas) ya están migradas.' % (
            NAME_POR_UNIDAD, NAME_POR_BULTO, NAME_POR_VOLUMEN, volumen_rules_count
        ))
        print('               No se vuelven a rotar márgenes para evitar desplazamientos duplicados.')
        pl_unidad = pl_por_unidad
        pl_bulto = pl_por_bulto
        pl_volumen = pl_por_volumen
    else:
        pl_src_pub = pl_publico_old or pl_por_unidad
        pl_src_may = pl_mayorista_old or pl_por_bulto

        if not pl_src_pub or not pl_src_may:
            print('[ERROR CRÍTICO] No se encontraron las listas base Público (%s) o Mayorista (%s).' % (
                pl_src_pub, pl_src_may
            ))
            abort_run = True

if not abort_run and not already_migrated:
    # ---------------------------------------------------------------------
    # 2. FOTO EN MEMORIA ANTES DE MODIFICAR NINGUNA REGLA
    # ---------------------------------------------------------------------
    sub('2. Captura de Snapshot Original (Público, Mayorista y Desglose)')
    pub_all_rules, orig_pub_by_tmpl = snapshot_pricelist_items(pl_src_pub)
    may_all_rules, orig_may_by_tmpl = snapshot_pricelist_items(pl_src_may)
    _, orig_des_by_tmpl = snapshot_pricelist_items(pl_desglose)

    print('  Reglas leídas de Público   (ID %s): %d (%d por producto)' % (
        pl_src_pub.id, len(pub_all_rules), len(orig_pub_by_tmpl)
    ))
    print('  Reglas leídas de Mayorista (ID %s): %d (%d por producto)' % (
        pl_src_may.id, len(may_all_rules), len(orig_may_by_tmpl)
    ))
    print('  Reglas leídas de Desglose  (ID %s): %d por producto' % (
        pl_desglose.id if pl_desglose else 'N/A', len(orig_des_by_tmpl)
    ))

    currency_ars = pl_src_pub.currency_id or env.company.currency_id
    company_id = pl_src_pub.company_id.id or env.company.id

    # ---------------------------------------------------------------------
    # 3. CREACIÓN Y CARGA DE "POR VOLUMEN (ARS)" (copia íntegra ex Mayorista)
    # ---------------------------------------------------------------------
    sub('3. Configuración de "%s" (Base ex Mayorista)' % NAME_POR_VOLUMEN)
    pl_volumen = pl_por_volumen
    if not pl_volumen:
        pl_volumen = Pricelist.create({
            'name': NAME_POR_VOLUMEN,
            'currency_id': currency_ars.id,
            'company_id': company_id,
            'sequence': 3,
            'active': True,
        })
        print('  [+] Lista creada: [ID %s] %s' % (pl_volumen.id, NAME_POR_VOLUMEN))
    else:
        pl_volumen.write({'active': True, 'sequence': 3})
        print('  [*] Lista existente reutilizada: [ID %s] %s' % (pl_volumen.id, pl_volumen.name))

    set_pricelist_name_all_langs(env, pl_volumen, NAME_POR_VOLUMEN)

    prev_vol_items = PricelistItem.search([('pricelist_id', '=', pl_volumen.id)])
    if prev_vol_items:
        print('  -> Limpiando %d reglas previas en %s...' % (len(prev_vol_items), NAME_POR_VOLUMEN))
        prev_vol_items.unlink()
        limpiar_memoria(env)

    vol_to_create = []
    vol_covered_tmpls = set()
    for r in may_all_rules:
        item_vals = dict(r, pricelist_id=pl_volumen.id)
        vol_to_create.append(item_vals)
        if r.get('product_tmpl_id'):
            vol_covered_tmpls.add(r['product_tmpl_id'])

    # Asegurar cobertura de los 969 de desglose si alguno no estaba en Mayorista
    vol_fallback_added = 0
    for code, meta in desglose_data.items():
        p = prod_by_code.get(code)
        if not p or p['id'] in vol_covered_tmpls:
            continue
        _, _, _, _, m_may, _ = meta
        fb = make_formula_rule(m_may)
        fb.update({'pricelist_id': pl_volumen.id, 'product_tmpl_id': p['id']})
        vol_to_create.append(fb)
        vol_covered_tmpls.add(p['id'])
        vol_fallback_added += 1

    print('  -> Insertando %d reglas en "%s" en bloques de %d...' % (
        len(vol_to_create), NAME_POR_VOLUMEN, CHUNK_SIZE
    ))
    for i in range(0, len(vol_to_create), CHUNK_SIZE):
        PricelistItem.create(vol_to_create[i:i + CHUNK_SIZE])
        limpiar_memoria(env)

    print('  [OK] "%s" cargada con %d reglas (%d desde fallback KP-13).' % (
        NAME_POR_VOLUMEN, len(vol_to_create), vol_fallback_added
    ))

    # ---------------------------------------------------------------------
    # 4. RENOMBRAR PÚBLICO -> "POR UNIDAD (ARS)" + INTEGRAR 969 DESGLOSES
    # ---------------------------------------------------------------------
    sub('4. Configuración de "%s" (Renombrando ID %s + 969 márgenes Desglose)' % (
        NAME_POR_UNIDAD, pl_src_pub.id
    ))
    pl_unidad = pl_src_pub
    pl_unidad.write({'active': True, 'sequence': 1})
    set_pricelist_name_all_langs(env, pl_unidad, NAME_POR_UNIDAD)

    desg_tmpl_ids = [prod_by_code[c]['id'] for c in desglose_data if c in prod_by_code]
    existing_unidad_items = PricelistItem.search([
        ('pricelist_id', '=', pl_unidad.id),
        ('applied_on', '=', '1_product'),
        ('product_tmpl_id', 'in', desg_tmpl_ids),
    ], order='id asc')
    unidad_item_by_tmpl = {}
    unidad_dups = PricelistItem.browse()
    for it in existing_unidad_items:
        if not it.min_quantity:
            if it.product_tmpl_id.id not in unidad_item_by_tmpl:
                unidad_item_by_tmpl[it.product_tmpl_id.id] = it
            else:
                unidad_dups |= it
    if unidad_dups:
        print('  -> Eliminando %d reglas duplicadas previas en Por Unidad...' % len(unidad_dups))
        unidad_dups.unlink()

    unidad_updated = 0
    unidad_created_vals = []
    unidad_unchanged = 0
    unidad_from_db_desg = 0
    unidad_from_fallback = 0

    for code, meta in desglose_data.items():
        p = prod_by_code.get(code)
        if not p:
            continue
        tmpl_id = p['id']
        _, ub, _, m_pub, _, m_des = meta

        des_rule = orig_des_by_tmpl.get(tmpl_id)
        # Usar regla de la lista Desglose de Odoo salvo que falte o tenga la fórmula pre-KP-13 dividida por bulto
        use_db_des = False
        if des_rule:
            if des_rule.get('compute_price') == 'fixed':
                use_db_des = True
            elif des_rule.get('compute_price') == 'formula' and des_rule.get('base') == 'standard_price':
                if not (ub > 1 and (des_rule.get('price_discount') or 0.0) > 0):
                    use_db_des = True

        if use_db_des:
            target_vals = dict(des_rule)
            unidad_from_db_desg += 1
        else:
            margen_eff = m_des if m_des > 0 else m_pub
            target_vals = make_formula_rule(margen_eff)
            target_vals['product_tmpl_id'] = tmpl_id
            unidad_from_fallback += 1

        existing_it = unidad_item_by_tmpl.get(tmpl_id)
        if existing_it:
            if rules_differ(existing_it, target_vals):
                existing_it.write(target_vals)
                unidad_updated += 1
            else:
                unidad_unchanged += 1
        else:
            target_vals['pricelist_id'] = pl_unidad.id
            unidad_created_vals.append(target_vals)

    if unidad_created_vals:
        for i in range(0, len(unidad_created_vals), CHUNK_SIZE):
            PricelistItem.create(unidad_created_vals[i:i + CHUNK_SIZE])
            limpiar_memoria(env)

    print('  [OK] "%s" (ID %s): %d reglas actualizadas, %d creadas, %d sin cambios.' % (
        NAME_POR_UNIDAD, pl_unidad.id, unidad_updated, len(unidad_created_vals), unidad_unchanged
    ))
    print('       Origen márgenes desglose: %d desde lista Desglose Odoo | %d desde fallback KP-13.' % (
        unidad_from_db_desg, unidad_from_fallback
    ))

    # ---------------------------------------------------------------------
    # 5. RENOMBRAR MAYORISTA -> "POR BULTO (ARS)" + 969 EX PÚBLICO
    # ---------------------------------------------------------------------
    sub('5. Configuración de "%s" (Renombrando ID %s + 969 márgenes ex Público)' % (
        NAME_POR_BULTO, pl_src_may.id
    ))
    pl_bulto = pl_src_may
    pl_bulto.write({'active': True, 'sequence': 2})
    set_pricelist_name_all_langs(env, pl_bulto, NAME_POR_BULTO)

    existing_bulto_items = PricelistItem.search([
        ('pricelist_id', '=', pl_bulto.id),
        ('applied_on', '=', '1_product'),
        ('product_tmpl_id', 'in', desg_tmpl_ids),
    ], order='id asc')
    bulto_item_by_tmpl = {}
    bulto_dups = PricelistItem.browse()
    for it in existing_bulto_items:
        if not it.min_quantity:
            if it.product_tmpl_id.id not in bulto_item_by_tmpl:
                bulto_item_by_tmpl[it.product_tmpl_id.id] = it
            else:
                bulto_dups |= it
    if bulto_dups:
        print('  -> Eliminando %d reglas duplicadas previas en Por Bulto...' % len(bulto_dups))
        bulto_dups.unlink()

    bulto_updated = 0
    bulto_created_vals = []
    bulto_unchanged = 0
    bulto_from_db_pub = 0
    bulto_from_fallback = 0

    for code, meta in desglose_data.items():
        p = prod_by_code.get(code)
        if not p:
            continue
        tmpl_id = p['id']
        _, _, _, m_pub, _, _ = meta

        pub_rule = orig_pub_by_tmpl.get(tmpl_id)
        if pub_rule:
            target_vals = dict(pub_rule)
            bulto_from_db_pub += 1
        else:
            target_vals = make_formula_rule(m_pub)
            target_vals['product_tmpl_id'] = tmpl_id
            bulto_from_fallback += 1

        existing_it = bulto_item_by_tmpl.get(tmpl_id)
        if existing_it:
            if rules_differ(existing_it, target_vals):
                existing_it.write(target_vals)
                bulto_updated += 1
            else:
                bulto_unchanged += 1
        else:
            target_vals['pricelist_id'] = pl_bulto.id
            bulto_created_vals.append(target_vals)

    if bulto_created_vals:
        for i in range(0, len(bulto_created_vals), CHUNK_SIZE):
            PricelistItem.create(bulto_created_vals[i:i + CHUNK_SIZE])
            limpiar_memoria(env)

    print('  [OK] "%s" (ID %s): %d reglas actualizadas, %d creadas, %d sin cambios.' % (
        NAME_POR_BULTO, pl_bulto.id, bulto_updated, len(bulto_created_vals), bulto_unchanged
    ))
    print('       Origen márgenes bulto (969 desg.): %d desde Público Odoo | %d desde fallback KP-13.' % (
        bulto_from_db_pub, bulto_from_fallback
    ))

if not abort_run:
    # ---------------------------------------------------------------------
    # 6. ORDENAR SECUENCIAS DE LAS LISTAS ACTIVAS
    # ---------------------------------------------------------------------
    sub('6. Normalización de Orden (sequence) de Listas Activas')
    seq_targets = [
        (pl_unidad, 1),
        (pl_bulto, 2),
        (pl_volumen, 3),
        (pls_map['30_dias'], 4),
        (pls_map['licitacion'], 5),
        (pls_map['lista_5'], 6),
        (pls_map['lista_6'], 7),
        (pls_map['dolares'], 10),
    ]
    for pl_rec, seq_num in seq_targets:
        if pl_rec:
            if pl_rec.sequence != seq_num:
                pl_rec.write({'sequence': seq_num})
            act_tag = '' if pl_rec.active else ' [ARCHIVADA]'
            print('  Seq %2d -> [ID %-3s] %s%s (%d reglas)' % (
                seq_num, pl_rec.id, pl_rec.name, act_tag,
                PricelistItem.search_count([('pricelist_id', '=', pl_rec.id)])
            ))

# -------------------------------------------------------------------------
# 7. CONTROL TRANSACCIONAL
# -------------------------------------------------------------------------
sub('7. Control Transaccional')
if abort_run:
    env.cr.rollback()
    print('[ABORTADO] Se ejecutó ROLLBACK por pre-requisitos pendientes.')
elif DRY_RUN:
    env.cr.rollback()
    print('[SIMULACIÓN COMPLETADA] Rollback ejecutado. Ningún dato fue modificado en la base.')
    print('Para aplicar definitivamente, ejecutar con DRY_RUN=0.')
else:
    env.cr.commit()
    print('[PRODUCCIÓN / PERSISTIDO] Commit ejecutado exitosamente. Listas Por Unidad, Por Bulto y Por Volumen listas.')

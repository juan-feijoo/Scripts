# -*- coding: utf-8 -*-
"""
================================================================================
04 - LISTAS DE PRECIOS ARS UNIFICADAS SEGÚN CONVENCIÓN KP-24 (EXACTA DESDE EXCEL)
================================================================================
Idempotente: calcula directamente el margen y la lista base de cada producto desde
`Sistema Cristian 27-10.xlsx` (sin "rotar" reglas previas en Odoo).

Estructura objetivo (preservando IDs existentes):
  Seq 1 | Por Unidad (ARS)  (reutiliza / renombra Público ID 1)
          - desglose=1 -> margen7 (fallback margenmin1 si margen7<=0)
          - desglose=0 -> margenmin1
  Seq 2 | Por Bulto (ARS)   (reutiliza / renombra Mayorista ID 25)
          - desglose=1 -> margenmin1
          - desglose=0 -> margenmin2
  Seq 3 | Por Volumen (ARS) (reutiliza / crea)
          - todos      -> margenmin2
  Seq 4 | 30 Días (ARS)     -> margenmin3
  Seq 5 | Licitación (ARS)  -> margenmay
  Seq 6 | Lista 5 (ARS)     -> margendis
  Seq 7 | Lista 6 (ARS)     -> margen6 (solo productos con margen6 > 0)
  Seq 10| Lista de Precios en Dólares (USD) -> SOLO costo neto fijo USD (script 03)

En TODAS las listas ARS:
  - Producto ARS -> formula, base='standard_price', price_discount = -margen
  - Producto USD -> formula, base='pricelist', base_pricelist_id = Lista USD,
                    price_discount = -margen  (Odoo convierte USD->ARS al TC vigente!)

Productos NO presentes en el Excel (ej. servicios o bajas) se preservan sin tocar.
Soporta DRY_RUN=1 (rollback) y DRY_RUN=0 (commit).
"""

h('04 - LISTAS ARS UNIFICADAS SEGÚN CONVENCIÓN KP-24 (EXCEL + USD EN VIVO)')

DRY_RUN = get_dry_run()
CHUNK_SIZE = 500
sub('Modo de Ejecución: %s' % ('DRY-RUN (Rollback)' if DRY_RUN else 'PRODUCCIÓN (Commit)'))

company = get_company(env)
cur_ars = company.currency_id
Pricelist = env['product.pricelist'].with_company(company).with_context(active_test=False)
Item = env['product.pricelist.item'].with_company(company).with_context(active_test=False)
Template = env['product.template'].with_company(company).with_context(active_test=False)

meta, xl_prods, _ = load_excel_snapshot()
skip_codes = get_skip_codes()
xl_by_code = {p['code']: p for p in xl_prods}

# Mapear templates por default_code
all_tmpls = Template.search_read([('default_code', '!=', False)], ['id', 'default_code', 'product_variant_count'])
tmpl_id_by_code = {}
code_by_tmpl_id = {}
multi_var_tmpl_ids = set()
for t in all_tmpls:
    dc = normalize_code(t['default_code'])
    if dc:
        tmpl_id_by_code[dc] = t['id']
        code_by_tmpl_id[t['id']] = dc
        if (t.get('product_variant_count') or 1) > 1:
            multi_var_tmpl_ids.add(t['id'])

# Resolver listas existentes
pls_map = resolve_kiddie_pricelists(env)
pl_usd = pls_map['dolares']
abort_run = False

if not pl_usd:
    if DRY_RUN and not get_shared_tx():
        cur_usd = env['res.currency'].with_context(active_test=False).search([('name', '=', 'USD')], limit=1)
        pl_usd = Pricelist.create({
            'name': NAME_DOLARES,
            'currency_id': cur_usd.id,
            'company_id': company.id,
            'sequence': 10,
            'active': True,
        })
        print('  [SIMULACIÓN] Creada cabecera temporal en memoria para "%s" (ID %s).' % (NAME_DOLARES, pl_usd.id))
    else:
        print('[ERROR CRÍTICO] No existe la Lista USD. Ejecutar primero el script 03.')
        abort_run = True

if not abort_run:
    sub('1. Cabeceras de Listas Objetivo (preservando IDs existentes)')

    def ensure_list(key, target_name, seq, fallback_key=None):
        rec = pls_map.get(key) or (pls_map.get(fallback_key) if fallback_key else None)
        if not rec:
            rec = Pricelist.create({
                'name': target_name,
                'currency_id': cur_ars.id,
                'company_id': company.id,
                'sequence': seq,
                'active': True,
            })
            set_pricelist_name_all_langs(env, rec, target_name)
            print('  [+] Creada    : Seq %2d | [ID %-3s] %s' % (seq, rec.id, target_name))
        else:
            if rec.currency_id.id != cur_ars.id:
                raise Exception('La lista [ID %s] %s no está en %s (moneda=%s)!' % (
                    rec.id, rec.name, cur_ars.name, rec.currency_id.name
                ))
            old_name = rec.name
            rec.write({'active': True, 'sequence': seq})
            set_pricelist_name_all_langs(env, rec, target_name)
            tag = 'Renombrada (%s -> %s)' % (old_name, target_name) if old_name != target_name else 'Reutilizada'
            print('  [*] Seq %2d | [ID %-3s] %s' % (seq, rec.id, tag))
        return rec

    specs = [
        ('por_unidad', NAME_POR_UNIDAD, 1, 'publico_old', False),
        ('por_bulto', NAME_POR_BULTO, 2, 'mayorista_old', False),
        ('por_volumen', NAME_POR_VOLUMEN, 3, None, False),
        ('30_dias', NAME_30_DIAS, 4, None, False),
        ('licitacion', NAME_LICITACION, 5, None, False),
        ('lista_5', NAME_LISTA_5, 6, None, False),
        ('lista_6', NAME_LISTA_6, 7, None, True),  # only_positive=True
    ]

    # Avisos funcionales del Excel (desglose con m7<=0 o 0<m7<m1)
    m7_zero = [p['code'] for p in xl_prods if p['desglose'] == 1 and p['m7_desg'] <= 0]
    m7_lt_m1 = [(p['code'], p['m1_pub'], p['m7_desg']) for p in xl_prods if p['desglose'] == 1 and 0 < p['m7_desg'] < p['m1_pub']]
    if m7_zero:
        print('  [NOTA] desglose=1 con margen7<=0 (Por Unidad usa fallback margenmin1): %s' % m7_zero)
    if m7_lt_m1:
        print('  [NOTA] desglose=1 con 0 < margen7 < margenmin1 (se respeta margen7 del Excel): %s' % m7_lt_m1)

    has_fields = set(Item._fields.keys())
    READ_FIELDS = [
        f for f in (
            'id', 'applied_on', 'product_tmpl_id', 'product_id',
            'min_quantity', 'date_start', 'date_end',
            'compute_price', 'base', 'base_pricelist_id',
            'price_discount', 'price_surcharge', 'price_round',
            'price_min_margin', 'price_max_margin',
        ) if f in has_fields
    ]

    def m2o_id(val):
        if isinstance(val, (list, tuple)):
            return val[0] if val else False
        return val or False

    sub('2. Sincronización de Reglas por Lista')
    for list_key, target_name, seq, fb_key, only_positive in specs:
        pl = ensure_list(list_key, target_name, seq, fallback_key=fb_key)

        rows = Item.search_read([('pricelist_id', '=', pl.id)], READ_FIELDS, order='id asc')
        existing_by_tmpl = {}
        to_unlink_ids = []
        preserved_non_xl = 0
        other_rules = 0

        for r in rows:
            app = r.get('applied_on')
            tid = m2o_id(r.get('product_tmpl_id'))
            if app == '0_product_variant':
                # Si es single-variant y está en Excel, eliminar para que no tape la regla 1_product
                if tid and tid not in multi_var_tmpl_ids and code_by_tmpl_id.get(tid) in xl_by_code:
                    to_unlink_ids.append(r['id'])
                else:
                    other_rules += 1
                continue
            if app != '1_product' or not tid:
                other_rules += 1
                continue
            if r.get('min_quantity') or r.get('date_start') or r.get('date_end'):
                other_rules += 1
                continue
            dc = code_by_tmpl_id.get(tid)
            if not dc or dc not in xl_by_code:
                preserved_non_xl += 1
                continue
            if tid not in existing_by_tmpl:
                existing_by_tmpl[tid] = r
            else:
                to_unlink_ids.append(r['id'])

        to_create = []
        # Agrupar writes por (base, base_pricelist_id, price_discount) para hacer bulk write() ultra-rápido!
        write_groups = {}
        unchanged = 0
        covered_tmpls = set()
        ars_count = 0
        usd_count = 0
        skipped_missing = 0

        for p in xl_prods:
            tid = tmpl_id_by_code.get(p['code'])
            if not tid:
                if p['code'] not in skip_codes:
                    skipped_missing += 1
                continue
            if tid in multi_var_tmpl_ids:
                continue
            margin = float(target_margin_for_list(p, list_key))
            if only_positive and margin <= 0:
                continue
            covered_tmpls.add(tid)
            if p['moneda'] == 'USD':
                base = 'pricelist'
                base_pl_id = pl_usd.id
                usd_count += 1
            else:
                base = 'standard_price'
                base_pl_id = False
                ars_count += 1
            disc = round(-margin, 4)

            ex = existing_by_tmpl.get(tid)
            if ex:
                same = (
                    ex.get('compute_price') == 'formula'
                    and ex.get('base') == base
                    and m2o_id(ex.get('base_pricelist_id')) == base_pl_id
                    and abs(float(ex.get('price_discount') or 0.0) - disc) <= 0.0005
                    and abs(float(ex.get('price_surcharge') or 0.0)) <= 0.0005
                    and abs(float(ex.get('price_round') or 0.0)) <= 0.0005
                    and abs(float(ex.get('price_min_margin') or 0.0)) <= 0.0005
                    and abs(float(ex.get('price_max_margin') or 0.0)) <= 0.0005
                )
                if same:
                    unchanged += 1
                else:
                    gkey = (base, base_pl_id, disc)
                    write_groups.setdefault(gkey, []).append(ex['id'])
            else:
                vals = {
                    'pricelist_id': pl.id,
                    'applied_on': '1_product',
                    'product_tmpl_id': tid,
                    'compute_price': 'formula',
                    'base': base,
                    'base_pricelist_id': base_pl_id,
                    'price_discount': disc,
                    'price_surcharge': 0.0,
                    'price_round': 0.0,
                    'price_min_margin': 0.0,
                    'price_max_margin': 0.0,
                }
                to_create.append({k: v for k, v in vals.items() if k in has_fields})

        # En Lista 6, quitar reglas de productos Excel cuyo margen6 hoy es 0
        if only_positive:
            for tid, ex in existing_by_tmpl.items():
                if tid not in covered_tmpls:
                    to_unlink_ids.append(ex['id'])

        # Ejecutar cambios
        if to_unlink_ids:
            for i in range(0, len(to_unlink_ids), CHUNK_SIZE):
                Item.browse(to_unlink_ids[i:i + CHUNK_SIZE]).unlink()
            limpiar_memoria(env)

        updated_count = 0
        for (base, base_pl_id, disc), ids in write_groups.items():
            wvals = {
                'compute_price': 'formula',
                'base': base,
                'base_pricelist_id': base_pl_id,
                'price_discount': disc,
                'price_surcharge': 0.0,
                'price_round': 0.0,
                'price_min_margin': 0.0,
                'price_max_margin': 0.0,
            }
            wvals = {k: v for k, v in wvals.items() if k in has_fields}
            for i in range(0, len(ids), CHUNK_SIZE):
                Item.browse(ids[i:i + CHUNK_SIZE]).write(wvals)
            updated_count += len(ids)
        if updated_count:
            limpiar_memoria(env)

        for i in range(0, len(to_create), CHUNK_SIZE):
            Item.create(to_create[i:i + CHUNK_SIZE])
            limpiar_memoria(env)

        print('      -> creadas=%d | actualizadas=%d | sin_cambios=%d | borradas=%d | ARS=%d | USD->pl=%d | no_xl=%d | otras=%d' % (
            len(to_create), updated_count, unchanged, len(to_unlink_ids),
            ars_count, usd_count, preserved_non_xl, other_rules,
        ))
        if skipped_missing:
            print('      [INFO] %d códigos Excel omitidos por no existir aún en Odoo.' % skipped_missing)

    # Asegurar sequence Lista USD = 10
    if pl_usd.sequence != 10:
        pl_usd.write({'sequence': 10})

    sub('3. Otras Listas Detectadas (sin modificar)')
    for extra_key in ('dolares_extra', 'combinadas_old', 'other'):
        for ex_pl in pls_map[extra_key]:
            rc = Item.search_count([('pricelist_id', '=', ex_pl.id)])
            print('  [REVISAR] %-14s [ID %s] %s (%s, active=%s, %d reglas)' % (
                extra_key, ex_pl.id, ex_pl.name, ex_pl.currency_id.name, ex_pl.active, rc
            ))

sub('Control Transaccional')
finish_tx(env, abort=abort_run, label='(04_listas_ars_unificadas_kp24)')

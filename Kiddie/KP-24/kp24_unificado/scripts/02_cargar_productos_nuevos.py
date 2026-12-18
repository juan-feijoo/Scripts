# -*- coding: utf-8 -*-
"""
================================================================================
02 - CARGA DE PRODUCTOS NUEVOS DESDE EXCEL (KP-24 UNIFICADO)
================================================================================
Crea ÚNICAMENTE los productos presentes en `Sistema Cristian 27-10.xlsx` que NO
existen todavía en Odoo (buscando por `default_code` en product.template y
product.product con active_test=False para no duplicar archivados).
- Productos ARS: `standard_price` = costo unitario ARS (dividido por uni_bulto si desglose=1).
- Productos USD: `standard_price` = 0.0 (el costo USD va en Lista USD en el script 03).
- Respeta `type='consu'` + `is_storable=True` (Odoo 19), impuestos IVA, categorías,
  barcode sin conflictos, proveedores (seller_ids) y UdM de bulto (si aplica).
Soporta DRY_RUN=1 (rollback) y DRY_RUN=0 (commit).
Variables opcionales:
  CREATE_MISSING_CATEGS=1  (default 1: crea categorías subrubro/rubro faltantes)
  CREATE_BULTO_UOM=1       (default 1: crea/vincula Bulto x N en uom_ids si existe el campo)
  REACTIVATE_ARCHIVED=0    (default 0: no reactiva archivados automáticamente)
"""

h('02 - CARGA DE PRODUCTOS NUEVOS DESDE EXCEL (KP-24 UNIFICADO)')

DRY_RUN = get_dry_run()
CREATE_MISSING_CATEGS = env_flag('CREATE_MISSING_CATEGS', '1')
CREATE_MISSING_SUPPLIERS = env_flag('CREATE_MISSING_SUPPLIERS', '1')
CREATE_BULTO_UOM = env_flag('CREATE_BULTO_UOM', '1')
REACTIVATE_ARCHIVED = env_flag('REACTIVATE_ARCHIVED', '0')
SKIP_CODES = get_skip_codes()
CHUNK_SIZE = 100

sub('Modo de Ejecución: %s' % ('DRY-RUN (Rollback)' if DRY_RUN else 'PRODUCCIÓN (Commit)'))

company = get_company(env)
Template = env['product.template'].with_company(company).with_context(active_test=False)
Product = env['product.product'].with_company(company).with_context(active_test=False)
Categ = env['product.category']
Tax = env['account.tax']
Uom = env['uom.uom']
Partner = env['res.partner'].with_context(active_test=False)
Currency = env['res.currency'].with_context(active_test=False)

meta, xl_prods, xl_provs = load_excel_snapshot()
cur_ars = company.currency_id
cur_usd = Currency.search([('name', '=', 'USD')], limit=1)

# -------------------------------------------------------------------------
# 1. DETECTAR QUÉ PRODUCTOS YA EXISTEN Y CUÁLES SON NUEVOS
# -------------------------------------------------------------------------
sub('1. Detección de Productos Nuevos vs Existentes')
all_tmpls = Template.search_read([], ['id', 'default_code', 'active', 'type', 'list_price'])
existing_by_code = {}
archived_by_code = {}
for t in all_tmpls:
    dc = normalize_code(t['default_code'])
    if dc:
        existing_by_code[dc] = t
        if not t['active']:
            archived_by_code[dc] = t

# También chequear default_code a nivel variante
missing_candidates = [p for p in xl_prods if p['code'] not in existing_by_code]
if missing_candidates:
    cand_codes = [p['code'] for p in missing_candidates]
    var_hits = Product.search_read([('default_code', 'in', cand_codes)], ['id', 'default_code', 'product_tmpl_id'])
    var_hit_codes = {normalize_code(v['default_code']) for v in var_hits}
    if var_hit_codes:
        print('  [INFO] %d códigos encontrados solo en variante (se omiten de creación): %s' % (
            len(var_hit_codes), sorted(var_hit_codes)[:15]
        ))
    new_prods = [p for p in missing_candidates if p['code'] not in var_hit_codes]
    if SKIP_CODES:
        skipped_manual = sorted(p['code'] for p in new_prods if p['code'] in SKIP_CODES)
        new_prods = [p for p in new_prods if p['code'] not in SKIP_CODES]
        if skipped_manual:
            print('  [OMITIDOS] Por lista de exclusión (prueba / duplicados Húsares, %d): %s' % (
                len(skipped_manual), skipped_manual
            ))
else:
    new_prods = []

archived_in_xl = [p['code'] for p in xl_prods if p['code'] in archived_by_code]
print('  Total Excel           : %d' % len(xl_prods))
print('  Ya existen en Odoo    : %d (archivados: %d)' % (len(xl_prods) - len(new_prods), len(archived_in_xl)))
print('  NUEVOS a crear        : %d (ARS=%d | USD=%d | desglose=1=%d)' % (
    len(new_prods),
    sum(1 for p in new_prods if p['moneda'] == 'ARS'),
    sum(1 for p in new_prods if p['moneda'] == 'USD'),
    sum(1 for p in new_prods if p['desglose'] == 1),
))

if archived_in_xl:
    if REACTIVATE_ARCHIVED:
        arch_ids = [archived_by_code[c]['id'] for c in archived_in_xl]
        Template.browse(arch_ids).write({'active': True})
        print('  [+] Reactivados %d productos archivados presentes en Excel.' % len(arch_ids))
    else:
        print('  [AVISO] %d productos existen archivados en Odoo (no se duplican; usar REACTIVATE_ARCHIVED=1 si corresponde): %s' % (
            len(archived_in_xl), archived_in_xl[:15]
        ))

# -------------------------------------------------------------------------
# 2. INFERIR CONVENCIONES DE PRODUCTOS EXISTENTES
# -------------------------------------------------------------------------
def detect_defaults():
    defs = {
        'type': 'consu',
        'is_storable': True if has_field('product.template', 'is_storable') else None,
        'list_price': 1.0,
        'available_in_pos': True if has_field('product.template', 'available_in_pos') else None,
    }
    sample = Template.search([
        ('active', '=', True),
        ('sale_ok', '=', True),
        ('type', '!=', 'service'),
        ('default_code', '!=', False),
    ], limit=50)
    if sample:
        types = [s.type for s in sample]
        defs['type'] = max(set(types), key=types.count)
        if has_field('product.template', 'is_storable'):
            st = [bool(s.is_storable) for s in sample]
            defs['is_storable'] = max(set(st), key=st.count)
        lps = [round(float(s.list_price or 0.0), 2) for s in sample]
        defs['list_price'] = max(set(lps), key=lps.count)
        if has_field('product.template', 'available_in_pos'):
            ap = [bool(s.available_in_pos) for s in sample]
            defs['available_in_pos'] = max(set(ap), key=ap.count)
    return defs


def build_tax_lookup():
    lookup = {'sale': {}, 'purchase': {}}
    for use in ('sale', 'purchase'):
        taxes = Tax.search([
            ('company_id', '=', company.id),
            ('type_tax_use', '=', use),
            ('active', '=', True),
        ], order='id asc')
        for t in taxes:
            amt = round(float(t.amount), 2)
            grp = (t.tax_group_id.name or '').lower() if has_field('account.tax', 'tax_group_id') and t.tax_group_id else ''
            nm = (t.name or '').lower()
            is_iva = ('iva' in grp) or ('iva' in nm) or ('vat' in grp) or ('vat' in nm)
            is_exempt = ('exent' in grp) or ('exent' in nm) or ('exempt' in grp) or ('exempt' in nm)
            cur = lookup[use].get(amt)
            if cur is None:
                lookup[use][amt] = t
            else:
                # Preferir IVA estándar / Exento para 0%
                cur_nm = (cur.name or '').lower()
                cur_grp = (cur.tax_group_id.name or '').lower() if has_field('account.tax', 'tax_group_id') and cur.tax_group_id else ''
                cur_iva = ('iva' in cur_nm) or ('vat' in cur_nm) or ('iva' in cur_grp) or ('vat' in cur_grp)
                cur_ex = ('exent' in cur_nm) or ('exempt' in cur_nm) or ('exent' in cur_grp) or ('exempt' in cur_grp)
                if amt == 0.0 and is_exempt and not cur_ex:
                    lookup[use][amt] = t
                elif amt > 0.0 and is_iva and not cur_iva:
                    lookup[use][amt] = t
    return lookup


if new_prods:
    sub('2. Preparando Valores por Defecto, Categorías, Impuestos, UdM y Proveedores')
    prod_defs = detect_defaults()
    print('  Convenciones inferidas: %s' % prod_defs)

    tax_lookup = build_tax_lookup()
    print('  Impuestos sale     : %s' % {k: (v.id, v.name) for k, v in tax_lookup['sale'].items()})
    print('  Impuestos purchase : %s' % {k: (v.id, v.name) for k, v in tax_lookup['purchase'].items()})

    base_uom = env.ref('uom.product_uom_unit', raise_if_not_found=False)
    if not base_uom:
        base_uom = Uom.search([('name', 'in', ['Units', 'Unidades', 'Unit(s)'])], limit=1)
    if not base_uom:
        raise Exception('No se encontró la unidad de medida base (Unidades / Units).')
    print('  UdM base: [ID %s] %s' % (base_uom.id, base_uom.name))

    # Cache de categorías
    all_categs = Categ.search([])
    categ_by_complete = {(c.complete_name or '').strip().lower(): c for c in all_categs}
    categ_by_leaf = {}
    for c in all_categs:
        categ_by_leaf.setdefault((c.name or '').strip().lower(), c)
    root_categ = env.ref('product.product_category_all', raise_if_not_found=False) or all_categs[:1]
    created_categs = 0
    created_categ_names = []

    def get_or_create_categ(subrubro, rubro):
        global created_categs
        sr = (subrubro or '').strip()
        rb = (rubro or '').strip()
        if not rb:
            if sr:
                rb, sr = sr, ''
            else:
                return root_categ
        # Match por complete_name
        if sr:
            cand = ('%s / %s' % (sr, rb)).lower()
            for cn, rec in categ_by_complete.items():
                if cn == cand or cn.endswith(' / ' + cand):
                    return rec
        if rb.lower() in categ_by_leaf:
            return categ_by_leaf[rb.lower()]
        if not CREATE_MISSING_CATEGS:
            return root_categ
        parent = root_categ
        if sr:
            sr_rec = categ_by_leaf.get(sr.lower())
            if not sr_rec:
                sr_rec = Categ.create({'name': sr, 'parent_id': root_categ.id if root_categ else False})
                categ_by_leaf[sr.lower()] = sr_rec
                categ_by_complete[(sr_rec.complete_name or '').strip().lower()] = sr_rec
                created_categs += 1
                created_categ_names.append(sr_rec.complete_name)
            parent = sr_rec
        rb_rec = Categ.create({'name': rb, 'parent_id': parent.id if parent else False})
        categ_by_leaf[rb.lower()] = rb_rec
        categ_by_complete[(rb_rec.complete_name or '').strip().lower()] = rb_rec
        created_categs += 1
        created_categ_names.append(rb_rec.complete_name)
        return rb_rec

    # Cache de UdM Bulto x N (Odoo 19: relative_uom_id + relative_factor)
    supports_uom_ids = has_field('product.template', 'uom_ids') and has_field('uom.uom', 'relative_uom_id') and has_field('uom.uom', 'relative_factor')
    bulto_uom_cache = {}
    created_uoms = 0
    if supports_uom_ids and CREATE_BULTO_UOM:
        for u in Uom.search([('relative_uom_id', '=', base_uom.id)]):
            rf = round(float(u.relative_factor or 0.0), 4)
            if rf > 1 and ('bulto' in (u.name or '').lower() or rf not in bulto_uom_cache):
                bulto_uom_cache[rf] = u
        print('  Soporte Odoo 19 uom_ids detectado (%d UdMs relativas cacheadas).' % len(bulto_uom_cache))
    else:
        print('  [INFO] No se crean UdMs alternativas de bulto (supports_uom_ids=%s, CREATE_BULTO_UOM=%s).' % (
            supports_uom_ids, CREATE_BULTO_UOM
        ))

    def get_or_create_bulto_uom(factor):
        global created_uoms
        rf = round(float(factor), 4)
        if rf <= 1 or not (supports_uom_ids and CREATE_BULTO_UOM):
            return None
        if rf in bulto_uom_cache:
            return bulto_uom_cache[rf]
        label = int(rf) if abs(rf - int(rf)) < 1e-6 else rf
        name = 'Bulto x %s' % label
        existing = Uom.search([('name', '=', name)], limit=1)
        if existing and existing.relative_uom_id.id == base_uom.id and abs((existing.relative_factor or 0.0) - rf) < 1e-4:
            bulto_uom_cache[rf] = existing
            return existing
        rec = Uom.create({
            'name': name,
            'relative_uom_id': base_uom.id,
            'relative_factor': rf,
        })
        bulto_uom_cache[rf] = rec
        created_uoms += 1
        return rec

    # Cache de proveedores (buscar en TODOS los res.partner para evitar duplicados)
    all_partners = Partner.search([])
    partner_by_vat = {}
    partner_by_name = {}
    for pt in all_partners:
        nv = normalize_vat(pt.vat)
        if nv:
            partner_by_vat.setdefault(nv, pt)
        nm = (pt.name or '').strip().lower()
        if nm:
            partner_by_name.setdefault(nm, pt)

    # Refs de localización argentina para alta de proveedores
    ar_country = env.ref('base.ar', raise_if_not_found=False)
    it_cuit = env.ref('l10n_ar.it_cuit', raise_if_not_found=False)
    afip_resp_map = {
        'IN': env.ref('l10n_ar.res_IVARI', raise_if_not_found=False),
        'RI': env.ref('l10n_ar.res_IVARI', raise_if_not_found=False),
        'MT': env.ref('l10n_ar.res_RM', raise_if_not_found=False),
        'CF': env.ref('l10n_ar.res_CF', raise_if_not_found=False),
        'EX': env.ref('l10n_ar.res_IVAE', raise_if_not_found=False),
    }
    ar_states = {}
    if ar_country and 'res.country.state' in env:
        for st in env['res.country.state'].search([('country_id', '=', ar_country.id)]):
            ar_states[(st.name or '').strip().lower()] = st

    created_suppliers = []

    def get_or_create_supplier(p):
        pinfo = xl_provs.get(p['numprv'], {})
        nv = normalize_vat(pinfo.get('vat'))
        if nv and nv in partner_by_vat:
            return partner_by_vat[nv]
        nm_raw = (pinfo.get('name') or p['nomprv'] or '').strip()
        nm = nm_raw.lower()
        if nm in ('', 's/proveedor', 'z'):
            return None
        if nm in partner_by_name:
            return partner_by_name[nm]
        # Match por prefijo (ej. nombre truncado a 30 chars en sistema Cristian)
        if len(nm) >= 10:
            hits = [rec for k, rec in partner_by_name.items() if k.startswith(nm) or nm.startswith(k)]
            if len(hits) == 1:
                return hits[0]
        if not CREATE_MISSING_SUPPLIERS:
            return None

        vals = {
            'name': nm_raw,
            'is_company': True,
            'supplier_rank': 1,
        }
        if pinfo.get('street'):
            vals['street'] = pinfo['street']
        if pinfo.get('city'):
            vals['city'] = pinfo['city']
        if pinfo.get('zip'):
            vals['zip'] = pinfo['zip']
        if pinfo.get('phone'):
            vals['phone'] = pinfo['phone']
        if pinfo.get('email'):
            vals['email'] = pinfo['email']
        if ar_country:
            vals['country_id'] = ar_country.id
        st_name = (pinfo.get('state') or '').strip().lower()
        if st_name and st_name in ar_states:
            vals['state_id'] = ar_states[st_name].id
        tipiva = (pinfo.get('tipiva') or '').strip().upper()
        resp_rec = afip_resp_map.get(tipiva)
        if resp_rec and has_field('res.partner', 'l10n_ar_afip_responsibility_type_id'):
            vals['l10n_ar_afip_responsibility_type_id'] = resp_rec.id

        vat_raw = (pinfo.get('vat') or '').strip()
        sup = None
        if nv and len(nv) == 11:
            vat_vals = dict(vals, vat=vat_raw)
            if it_cuit and has_field('res.partner', 'l10n_latam_identification_type_id'):
                vat_vals['l10n_latam_identification_type_id'] = it_cuit.id
            try:
                with env.cr.savepoint():
                    sup = Partner.create(vat_vals)
            except Exception as e:
                print('  [AVISO] Proveedor %r: CUIT %r rechazado (%s); se crea sin CUIT.' % (nm_raw, vat_raw, e))
        if not sup:
            sup = Partner.create(vals)

        partner_by_name[nm] = sup
        if sup.vat:
            partner_by_vat[normalize_vat(sup.vat)] = sup
        if nv:
            partner_by_vat.setdefault(nv, sup)
        created_suppliers.append((sup.id, sup.name, sup.vat or '-', tipiva or '-'))
        return sup

    # Cache de codartpro ya existentes por proveedor para omitir duplicados reales
    existing_sup_codes = set()
    if 'product.supplierinfo' in env and has_field('product.supplierinfo', 'product_code'):
        for si in env['product.supplierinfo'].search_read([('product_code', '!=', False)], ['partner_id', 'product_code']):
            if si.get('partner_id') and si.get('product_code'):
                existing_sup_codes.add((si['partner_id'][0], str(si['product_code']).strip().lower()))

    # Barcodes ya usados en Odoo
    used_barcodes = set(
        b['barcode'] for b in Product.search_read([('barcode', '!=', False)], ['barcode']) if b.get('barcode')
    )

    # -------------------------------------------------------------------------
    # 3. CREACIÓN EN LOTES
    # -------------------------------------------------------------------------
    sub('3. Creando Productos Nuevos (candidatos=%d)' % len(new_prods))
    vals_batch = []
    skipped_barcodes = []
    skipped_dup_vendor_code = []
    weird_taxes = []
    missing_suppliers = set()
    created_ids = []
    created_ars = 0
    created_usd = 0
    created_desg = 0
    sellers_created = 0

    for p in new_prods:
        sup = get_or_create_supplier(p)
        vcode_clean = (p['codartpro'] or '').strip().lower()
        if sup and vcode_clean and (sup.id, vcode_clean) in existing_sup_codes:
            skipped_dup_vendor_code.append((p['code'], sup.name, p['codartpro'], p['name'][:40]))
            continue

        categ = get_or_create_categ(p['subrubro'], p['rubro'])
        tasa = round(float(p['tasa'] or 0.0), 2)
        s_tax = tax_lookup['sale'].get(tasa)
        p_tax = tax_lookup['purchase'].get(tasa)
        if not s_tax:
            weird_taxes.append((p['code'], tasa))
            s_tax = tax_lookup['sale'].get(21.0)
        if not p_tax:
            p_tax = tax_lookup['purchase'].get(21.0)

        bc = p['barcode']
        bc_to_set = False
        if bc:
            if p['bc_dup'] or bc in used_barcodes:
                skipped_barcodes.append((p['code'], bc))
            else:
                bc_to_set = bc
                used_barcodes.add(bc)

        std_price = 0.0 if p['moneda'] == 'USD' else (p['costo_unit_ars'] if p['costo_bulto_ars'] > 0 else 0.0)

        vals = {
            'name': p['name'] or ('PRODUCTO %s' % p['code']),
            'default_code': p['code'],
            'type': prod_defs['type'],
            'sale_ok': True,
            'purchase_ok': True,
            'list_price': prod_defs['list_price'],
            'standard_price': std_price,
            'categ_id': categ.id if categ else False,
            'uom_id': base_uom.id,
        }
        if prod_defs['is_storable'] is not None:
            vals['is_storable'] = prod_defs['is_storable']
        if has_field('product.template', 'uom_po_id'):
            vals['uom_po_id'] = base_uom.id
        if prod_defs['available_in_pos'] is not None:
            vals['available_in_pos'] = prod_defs['available_in_pos']
        if has_field('product.template', 'tracking'):
            vals['tracking'] = 'none'
        if bc_to_set:
            vals['barcode'] = bc_to_set
        if s_tax:
            vals['taxes_id'] = [(6, 0, [s_tax.id])]
        if p_tax:
            vals['supplier_taxes_id'] = [(6, 0, [p_tax.id])]

        if p['desglose'] == 1 and p['ub_eff'] > 1:
            b_uom = get_or_create_bulto_uom(p['ub_eff'])
            if b_uom:
                vals['uom_ids'] = [(4, b_uom.id)]
                created_desg += 1

        if sup:
            sup_cur = cur_usd if (p['moneda'] == 'USD' and cur_usd) else cur_ars
            sup_price = p['costo_bulto_usd'] if p['moneda'] == 'USD' else p['costo_bulto_ars']
            si_vals = {
                'partner_id': sup.id,
                'min_qty': 1.0,
                'price': sup_price if sup_price > 0 else 0.0,
                'currency_id': sup_cur.id,
            }
            if p['codartpro'] and has_field('product.supplierinfo', 'product_code'):
                si_vals['product_code'] = p['codartpro']
                existing_sup_codes.add((sup.id, vcode_clean))
            vals['seller_ids'] = [(0, 0, si_vals)]
            sellers_created += 1
        elif p['nomprv'] and p['nomprv'].strip().lower() not in ('s/proveedor', 'z'):
            missing_suppliers.add((p['numprv'], p['nomprv']))

        if p['moneda'] == 'USD':
            created_usd += 1
        else:
            created_ars += 1

        vals_batch.append(vals)

    for i in range(0, len(vals_batch), CHUNK_SIZE):
        recs = Template.create(vals_batch[i:i + CHUNK_SIZE])
        created_ids.extend(recs.ids)
        limpiar_memoria(env)

    print('  [OK] Creados %d productos nuevos (ARS=%d | USD=%d | con Bulto uom_ids=%d).' % (
        len(created_ids), created_ars, created_usd, created_desg
    ))
    print('       Proveedores creados: %d %s' % (len(created_suppliers), created_suppliers))
    print('       Categorías creadas: %d %s | UdMs Bulto creadas: %d | Supplierinfo creados: %d' % (
        created_categs, created_categ_names, created_uoms, sellers_created
    ))
    if skipped_dup_vendor_code:
        print('  [OMITIDOS] Por código de proveedor ya existente (%d): %s' % (
            len(skipped_dup_vendor_code), skipped_dup_vendor_code
        ))
    if skipped_barcodes:
        print('  [AVISO] Barcodes omitidos por duplicado (%d): %s' % (len(skipped_barcodes), skipped_barcodes[:15]))
    if weird_taxes:
        print('  [AVISO] Tasas IVA atípicas asignadas a 21%% (%d): %s' % (len(weird_taxes), weird_taxes[:10]))
    if missing_suppliers:
        print('  [AVISO] Proveedores no encontrados en res.partner (%d): %s' % (
            len(missing_suppliers), sorted(missing_suppliers)[:15]
        ))
    print('  Productos creados (%d):' % len(created_ids))
    for rec in Template.browse(created_ids[:60]):
        print('    [ID %s] [%s] std=%.2f | %s' % (
            rec.id, rec.default_code, rec.standard_price, (rec.name or '')[:55]
        ))
    if len(created_ids) > 60:
        print('    ... (%d más)' % (len(created_ids) - 60))
else:
    print('  [OK] No hay productos nuevos para crear. Todos los del Excel ya existen en Odoo.')

sub('Control Transaccional')
finish_tx(env, abort=False, label='(02_cargar_productos_nuevos)')

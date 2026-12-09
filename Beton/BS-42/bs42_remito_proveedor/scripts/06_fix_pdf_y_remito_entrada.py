# -*- coding: utf-8 -*-
# 06 - Fix QWeb PDF Remito AR (header_address.image_1920) + Habilitación segura Remito Proveedor en Recepciones
# Pegar directo dentro de `odoo-bin shell -d $PGDATABASE --no-http`

DRY_RUN = False                   # True = simula, prueba render HTML y hace rollback | False = guarda con commit()
FIX_PDF_HEADER = True            # Corrige AttributeError: 'res.company' object has no attribute 'image_1920'
FIX_REMITO_RECEPCIONES = True    # Habilita Número de Remito en Recepciones (incoming) y bloquea botón Enviar Remito fuera de Salidas

print("=" * 90)
print(f"EJECUTANDO FIX BS-42 | DRY_RUN={DRY_RUN} | FIX_PDF={FIX_PDF_HEADER} | FIX_RECEPCIONES={FIX_REMITO_RECEPCIONES}")
print("=" * 90)


def upsert_view(name, key, model, inherit_xmlid, arch_db, view_type=None, priority=90):
    parent = env.ref(inherit_xmlid, raise_if_not_found=True)
    vals = {
        'name': name,
        'key': key,
        'model': model,
        'inherit_id': parent.id,
        'mode': 'extension',
        'priority': priority,
        'active': True,
        'arch_db': arch_db,
    }
    if view_type:
        vals['type'] = view_type
    existing = env['ir.ui.view'].with_context(active_test=False).search([('key', '=', key)], limit=1)
    if not existing:
        existing = env['ir.ui.view'].with_context(active_test=False).search([
            ('name', '=', name),
            ('inherit_id', '=', parent.id),
        ], limit=1)
    if existing:
        existing.write(vals)
        print(f"  [ACTUALIZADA] Vista id={existing.id} ({name})")
        return existing
    created = env['ir.ui.view'].create(vals)
    print(f"  [CREADA]      Vista id={created.id} ({name})")
    return created


# 1) FIX REPORTE PDF: pasar o.company_id.partner_id (res.partner) en header_address
if FIX_PDF_HEADER:
    print("\n--- 1. Aplicando fix QWeb en l10n_ar_stock.report_delivery_document ---")
    qweb_arch = """<data>
    <xpath expr="//t[@t-set='header_address']" position="attributes">
        <attribute name="t-value">o.company_id.partner_id</attribute>
    </xpath>
</data>"""
    upsert_view(
        name='beton.fix.l10n_ar_stock.header_address',
        key='beton.fix_l10n_ar_stock_header_address',
        model=False,
        inherit_xmlid='l10n_ar_stock.report_delivery_document',
        arch_db=qweb_arch,
        view_type='qweb',
    )
    try:
        env.registry.clear_cache('templates')
    except Exception:
        env.registry.clear_cache()

    sample_picking = env['stock.picking'].search([('l10n_ar_delivery_guide_number', '!=', False)], order='id desc', limit=1)
    if not sample_picking:
        sample_picking = env['stock.picking'].search([], order='id desc', limit=1)
    if sample_picking:
        html_out, _ = env['ir.actions.report']._render_qweb_html(
            'l10n_ar_stock.report_delivery_guide', sample_picking.ids
        )
        print(f"  [TEST QWEB OK] Renderizado exitoso sobre {sample_picking.name} (id={sample_picking.id}): {len(html_out)} bytes.")

# 2) HABILITAR NÚMERO DE REMITO EN RECEPCIONES SIN PRENDER BOTÓN 'ENVIAR REMITO'
if FIX_REMITO_RECEPCIONES:
    print("\n--- 2. Aplicando vistas seguras de Número de Remito para Recepciones (incoming) ---")
    form_arch = """<data>
    <xpath expr="//field[@name='l10n_ar_delivery_guide_number']" position="attributes">
        <attribute name="invisible">country_code != 'AR' or picking_type_code not in ('incoming', 'outgoing')</attribute>
        <attribute name="readonly">picking_type_code != 'incoming' or state in ('done', 'cancel')</attribute>
        <attribute name="force_save">1</attribute>
    </xpath>
    <xpath expr="//button[@name='l10n_ar_action_send_delivery_guide']" position="attributes">
        <attribute name="invisible">country_code != 'AR' or picking_type_code != 'outgoing' or not l10n_ar_allow_send_delivery_guide</attribute>
    </xpath>
</data>"""
    upsert_view(
        name='beton.stock.picking.form.safe.supplier.delivery.guide',
        key='beton.stock_picking_form_safe_supplier_delivery_guide',
        model='stock.picking',
        inherit_xmlid='l10n_ar_stock.stock_picking_form_inherit_l10n_ar_stock',
        arch_db=form_arch,
    )

    list_arch = """<data>
    <xpath expr="//field[@name='origin']" position="after">
        <field name="l10n_ar_delivery_guide_number" optional="show"/>
    </xpath>
</data>"""
    upsert_view(
        name='beton.stock.picking.list.delivery.guide',
        key='beton.stock_picking_list_delivery_guide',
        model='stock.picking',
        inherit_xmlid='stock.vpicktree',
        arch_db=list_arch,
    )

    search_arch = """<data>
    <xpath expr="//field[@name='name']" position="after">
        <field name="l10n_ar_delivery_guide_number"/>
    </xpath>
</data>"""
    upsert_view(
        name='beton.stock.picking.search.delivery.guide',
        key='beton.stock_picking_search_delivery_guide',
        model='stock.picking',
        inherit_xmlid='stock.view_picking_internal_search',
        arch_db=search_arch,
    )

if DRY_RUN:
    env.cr.rollback()
    print("\n[ROLLBACK OK] DRY_RUN=True -> Simulación y test exitosos. Cambiá DRY_RUN = False para guardar.")
else:
    env.cr.commit()
    print("\n[COMMIT OK] Cambios guardados en la base de datos.")

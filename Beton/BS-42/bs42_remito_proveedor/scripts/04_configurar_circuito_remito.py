# -*- coding: utf-8 -*-
# 04 - Configuración de Recepciones (voucher_required) y limpieza visual de campo nativo
# POR DEFECTO CORRE EN DRY_RUN = True (simula los cambios y hace rollback).
# Para aplicar de verdad (luego de tener stock_voucher instalado): pasar DRY_RUN=0.

company = get_company()
h('04 - CONFIGURACIÓN DE REMITO DE PROVEEDOR EN RECEPCIONES (%s) [%s]' % (
    company.name, 'DRY-RUN' if DRY_RUN else 'APLICANDO CAMBIOS'
))
print('DRY_RUN                        : %s' % DRY_RUN)
print('Compañía                       : %s (id=%s)' % (company.name, company.id))
print('VOUCHER_REQUIRED en incoming   : %s' % VOUCHER_REQUIRED)
print('HIDE_NATIVE_GUIDE_NON_OUTGOING : %s' % HIDE_NATIVE_GUIDE_NON_OUTGOING)

sv_mod = env['ir.module.module'].search([('name', '=', 'stock_voucher')], limit=1)
sv_installed = bool(sv_mod and sv_mod.state == 'installed')
print('Estado de stock_voucher en BD  : %s' % (sv_mod.state if sv_mod else 'no registrado aún'))

incoming_types = env['stock.picking.type'].search([
    ('company_id', '=', company.id),
    ('code', '=', 'incoming'),
])

sub('1. Tipos de Operación de Recepción (incoming) encontrados: %d' % len(incoming_types))
for pt in incoming_types:
    print('  - [id=%s] %s (warehouse=%s)' % (pt.id, pt.display_name, pt.warehouse_id.display_name))
    if sv_installed and has_field('stock.picking.type', 'voucher_required'):
        old_vr = pt.voucher_required
        old_br = pt.book_required if has_field('stock.picking.type', 'book_required') else None
        vals = {'voucher_required': VOUCHER_REQUIRED}
        if has_field('stock.picking.type', 'book_required'):
            vals['book_required'] = False
        pt.write(vals)
        print('    -> voucher_required: %s -> %s | book_required: %s -> %s' % (
            old_vr, pt.voucher_required, old_br, getattr(pt, 'book_required', None)
        ))
    else:
        print('    -> (Pendiente instalar stock_voucher para habilitar campo voucher_required)')

sub('2. Verificación de protección en campo nativo l10n_ar_delivery_guide_number')
native_field = env['ir.model.fields'].search([
    ('model', '=', 'stock.picking'),
    ('name', '=', 'l10n_ar_delivery_guide_number'),
], limit=1)
if native_field:
    print('  ir.model.fields readonly actual = %s' % native_field.readonly)
    if not native_field.readonly:
        print('  !! Estaba en readonly=False en ir.model.fields; restaurando readonly=True para proteger salidas CAI.')
        safe(native_field.write, {'readonly': True})
else:
    print('  (No existe l10n_ar_delivery_guide_number)')

if HIDE_NATIVE_GUIDE_NON_OUTGOING and sv_installed:
    sub('3. Vista heredada para ocultar l10n_ar_delivery_guide_number fuera de outgoing')
    parent_view = env.ref('l10n_ar_stock.stock_picking_form_inherit_l10n_ar_stock', raise_if_not_found=False)
    if parent_view:
        view_name = 'beton.stock.picking.form.hide.native.guide.non.outgoing'
        arch = """<data>
    <xpath expr="//field[@name='l10n_ar_delivery_guide_number']" position="attributes">
        <attribute name="invisible">country_code != 'AR' or picking_type_code != 'outgoing'</attribute>
    </xpath>
</data>"""
        existing = env['ir.ui.view'].with_context(active_test=False).search([
            ('name', '=', view_name),
            ('model', '=', 'stock.picking'),
        ], limit=1)
        if existing:
            existing.write({'arch_db': arch, 'active': True, 'inherit_id': parent_view.id})
            print('  Vista actualizada: [id=%s] %s' % (existing.id, view_name))
        else:
            created = env['ir.ui.view'].create({
                'name': view_name,
                'model': 'stock.picking',
                'inherit_id': parent_view.id,
                'priority': 90,
                'arch_db': arch,
            })
            print('  Vista creada: [id=%s] %s (oculta Número de Remito nativo en Recepciones/Internas)' % (
                created.id, view_name
            ))
    else:
        print('  (No se encontró vista padre l10n_ar_stock.stock_picking_form_inherit_l10n_ar_stock)')
elif HIDE_NATIVE_GUIDE_NON_OUTGOING and not sv_installed:
    sub('3. Vista para ocultar campo nativo en Recepciones')
    print('  (Se creará recién cuando stock_voucher esté instalado, para no ocultar el campo antes de tiempo)')

if DRY_RUN:
    env.cr.rollback()
    print('\n[ROLLBACK OK] DRY_RUN=True: Simulación terminada sin guardar cambios.')
else:
    if not sv_installed:
        env.cr.rollback()
        print('\n[ROLLBACK] Como stock_voucher aún no está instalado, no se guardaron cambios de configuración.')
    else:
        env.cr.commit()
        print('\n[COMMIT OK] Configuración de Recepciones y protección visual aplicadas en BD.')

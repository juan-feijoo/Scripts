# -*- coding: utf-8 -*-
# 02 - Auditoría de Tipos de Operación (Recepciones/Entregas), campo nativo y vistas Studio
# SOLO LECTURA (cierra con rollback).

company = get_company()
h('02 - AUDITORÍA DE TIPOS DE OPERACIÓN Y VISTAS DE REMITO (%s)' % company.name)

sub('1. Compañías en la base')
for c in env['res.company'].search([]):
    dump(c, prefixes=['l10n_ar_'], names=['name', 'country_code', 'vat'])

sub('2. Tipos de Operación de Inventario (stock.picking.type) de %s' % company.name)
ptypes = env['stock.picking.type'].with_context(active_test=False).search([
    '|', ('company_id', '=', company.id), ('company_id', '=', False)
], order='company_id, sequence, id')
for pt in ptypes:
    sub('Picking Type: %s (id=%s, code=%s, active=%s)' % (pt.display_name, pt.id, pt.code, pt.active))
    dump(
        pt,
        prefixes=['l10n_ar_', 'voucher', 'book', 'x_studio_'],
        names=['name', 'code', 'sequence_code', 'warehouse_id', 'company_id', 'show_operations'],
    )

sub('3. Definición en BD (ir.model.fields) de campos de remito en stock.picking')
f_records = env['ir.model.fields'].search([
    ('model', '=', 'stock.picking'),
    '|', '|',
    ('name', 'ilike', 'delivery_guide'),
    ('name', 'ilike', 'voucher'),
    ('name', 'ilike', 'remito'),
])
for frec in f_records:
    print('  Campo %-38s ttype=%-10s state=%-8s readonly=%-5s store=%-5s write_uid=%s (%s)' % (
        frec.name, frec.ttype, frec.state, frec.readonly, frec.store,
        frec.write_uid.display_name, frec.write_date
    ))

sub('4. Vistas de stock.picking y stock.picking.type que tocan remitos o Studio')
views = env['ir.ui.view'].with_context(active_test=False).search([
    ('model', 'in', ['stock.picking', 'stock.picking.type']),
    '|', '|', '|',
    ('arch_db', 'ilike', 'l10n_ar_delivery_guide_number'),
    ('arch_db', 'ilike', 'voucher'),
    ('name', 'ilike', 'studio'),
    ('key', 'ilike', 'studio'),
], order='model, priority, id')

if not views:
    print('  (No se encontraron vistas coincidentes)')
for v in views:
    sub('[Vista id=%s] model=%s active=%s priority=%s name=%s xml_id=%s' % (
        v.id, v.model, v.active, v.priority, v.name, v.xml_id
    ))
    print('  inherit_id: %s (id=%s)' % (v.inherit_id.display_name, v.inherit_id.id) if v.inherit_id else '  inherit_id: False')
    print('  write_uid : %s (%s)' % (v.write_uid.display_name, v.write_date))
    print(v.arch_db)

sub('5. Últimas 5 recepciones (incoming) para ver datos actuales')
pickings = env['stock.picking'].search([
    ('company_id', '=', company.id),
    ('picking_type_code', '=', 'incoming'),
], order='id desc', limit=5)
for pk in pickings:
    sub('Picking %s (id=%s, state=%s)' % (pk.name, pk.id, pk.state))
    dump(
        pk,
        prefixes=['l10n_ar_', 'voucher', 'x_studio_'],
        names=['name', 'partner_id', 'origin', 'picking_type_id', 'state', 'scheduled_date', 'date_done'],
    )

env.cr.rollback()
print('\n[ROLLBACK OK] Auditoría finalizada sin cambios.')

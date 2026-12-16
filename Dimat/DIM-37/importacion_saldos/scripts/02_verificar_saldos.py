# -*- coding: utf-8 -*-
# 02 - Verificación post-importación (solo lectura)
import os
import re
from collections import defaultdict

company = get_company()
h('02 - VERIFICACIÓN DE SALDOS EN ODOO (%s)' % company.name)

data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_saldos_data.py'),
    os.path.expanduser('~/tmp/importacion_saldos/scripts/_saldos_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
if not data_file:
    raise RuntimeError('No se encontró scripts/_saldos_data.py')
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

Move = env['account.move'].with_company(company)
for mref, expected_total in [
    ('APERTURA-CLIENTES-DIM37', round(sum(x[4] for x in CUSTOMER_LINES), 2)),
    ('APERTURA-PROVEEDORES-DIM37', round(sum(x[4] for x in SUPPLIER_LINES), 2)),
]:
    sub('Asiento %s' % mref)
    m = Move.search([('company_id', '=', company.id), ('ref', '=', mref), ('state', '!=', 'cancel')], limit=1)
    if not m:
        print('  NO encontrado en DB (si corriste en DRY_RUN=True, es lo esperado).')
        continue
    print('  id=%s | name=%s | date=%s | state=%s | journal=%s | líneas=%s' % (
        m.id, m.name, m.date, m.state, m.journal_id.code, len(m.line_ids)))
    partner_lines = m.line_ids.filtered(lambda l: l.partner_id)
    bridge_lines = m.line_ids.filtered(lambda l: not l.partner_id)
    net_partners = round(sum(partner_lines.mapped('balance')), 2)
    net_bridge = round(sum(bridge_lines.mapped('balance')), 2)
    print('  Neto partners en asiento: %18.2f | Esperado Excel: %18.2f | Diff: %.2f' % (
        net_partners, expected_total, net_partners - expected_total))
    print('  Neto cuenta puente      : %18.2f' % net_bridge)

sub('Saldo de cuenta puente 6.0.0.00.030 en toda la compañía')
bridge = env['account.account'].with_company(company).search([('code', '=', '6.0.0.00.030')], limit=1)
if bridge:
    amls = env['account.move.line'].with_company(company).search([
        ('company_id', '=', company.id),
        ('account_id', '=', bridge.id),
        ('parent_state', '=', 'posted'),
    ])
    print('  Cuenta [id=%s] %s | líneas posted=%s | saldo=%18.2f' % (
        bridge.id, bridge.name, len(amls), sum(amls.mapped('balance'))))
else:
    print('  Cuenta puente 6.0.0.00.030 aún no creada en DB.')

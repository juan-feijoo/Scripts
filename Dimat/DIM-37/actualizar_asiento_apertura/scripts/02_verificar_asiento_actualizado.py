# -*- coding: utf-8 -*-
# 02 - Verificación de asientos de apertura actualizados al 17/12 (solo lectura)
import os

company = get_company()
h('02 - VERIFICACIÓN ASIENTOS DE APERTURA ACTUALIZADOS (%s)' % company.name)

data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_apertura_1712_data.py'),
    os.path.expanduser('~/tmp/actualizar_asiento_apertura/scripts/_apertura_1712_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

Move = env['account.move'].with_company(company)
for mref, exp_total in [
    ('APERTURA-CLIENTES-DIM37-1712', round(sum(x[2] for x in CUS_ALL_EXPECTED_1712), 2)),
    ('APERTURA-PROVEEDORES-DIM37-1712', round(sum(x[2] for x in SUP_ALL_EXPECTED_1712), 2)),
]:
    sub('Asiento %s' % mref)
    m = Move.search([('company_id', '=', company.id), ('ref', '=', mref), ('state', '!=', 'cancel')], limit=1)
    if not m:
        print('  NO encontrado aún con ref=%s (si corriste DRY_RUN=True, es lo esperado).' % mref)
        continue
    plines = m.line_ids.filtered(lambda l: l.partner_id)
    blines = m.line_ids.filtered(lambda l: not l.partner_id)
    rec_cnt = len(plines.filtered(lambda l: l.reconciled or abs(l.amount_residual - l.balance) >= 0.01))
    print('  id=%s | name=%s | date=%s | state=%s | líneas=%s | conciliadas=%s' % (
        m.id, m.name, m.date, m.state, len(m.line_ids), rec_cnt))
    print('  Neto partners: %18.2f | Excel 17/12: %18.2f | Diff: %.2f' % (
        sum(plines.mapped('balance')), exp_total, sum(plines.mapped('balance')) - exp_total))
    print('  Neto puente  : %18.2f' % sum(blines.mapped('balance')))

sub('Saldo total cuenta puente 6.0.0.00.030')
bridge = env['account.account'].with_company(company).search([('code', '=', '6.0.0.00.030')], limit=1)
if bridge:
    amls = env['account.move.line'].with_company(company).search([
        ('company_id', '=', company.id),
        ('account_id', '=', bridge.id),
        ('parent_state', '=', 'posted'),
    ])
    print('  Cuenta [id=%s] %s | apuntes posted=%s | saldo=%.2f' % (
        bridge.id, bridge.name, len(amls), sum(amls.mapped('balance'))))

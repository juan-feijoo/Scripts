# -*- coding: utf-8 -*-
# 02 - Movimientos contables existentes y saldos abiertos actuales en Odoo
company = get_company()
h('02 - MOVIMIENTOS EXISTENTES Y SALDOS ABIERTOS (%s)' % company.name)

Move = env['account.move'].with_company(company)
Aml = env['account.move.line'].with_company(company)

sub('Resumen de account.move por move_type y state')
if hasattr(Move, '_read_group'):
    for mt, st, cnt, tot in Move._read_group(
        [('company_id', '=', company.id)],
        groupby=['move_type', 'state'],
        aggregates=['__count', 'amount_total:sum'],
    ):
        print('  %-18s %-10s count=%5d total=%18.2f' % (mt, st, cnt, tot or 0.0))
else:
    for g in Move.read_group(
        [('company_id', '=', company.id)],
        ['amount_total'],
        ['move_type', 'state'],
        lazy=False,
    ):
        print('  %-18s %-10s count=%5d total=%18.2f' % (
            g['move_type'], g['state'], g['__count'], g.get('amount_total', 0.0) or 0.0))

first_m = Move.search([('company_id', '=', company.id)], order='date asc, id asc', limit=1)
last_m = Move.search([('company_id', '=', company.id)], order='date desc, id desc', limit=1)
print('\n  Rango fechas account.move: %s -> %s' % (
    first_m.date if first_m else None, last_m.date if last_m else None))

sub('Pagos existentes (account.payment)')
Pay = env['account.payment'].with_company(company)
print('  Total pagos en compañía: %s' % Pay.search_count([('company_id', '=', company.id)]))

sub('Líneas abiertas en cuentas a cobrar / pagar (posted, reconciled=False)')
open_lines = Aml.search([
    ('company_id', '=', company.id),
    ('parent_state', '=', 'posted'),
    ('reconciled', '=', False),
    ('account_id.account_type', 'in', ['asset_receivable', 'liability_payable']),
])
print('  Cantidad de líneas abiertas: %s' % len(open_lines))

by_type = {}
by_partner = {}
for l in open_lines:
    at = l.account_id.account_type
    by_type[at] = by_type.get(at, 0.0) + l.amount_residual
    key = (at, l.partner_id.id or 0, l.partner_id.name or '<SIN PARTNER>')
    by_partner[key] = by_partner.get(key, 0.0) + l.amount_residual

for at, tot in sorted(by_type.items()):
    print('  Total abierto %-20s: %18.2f' % (at, tot))

if by_partner:
    sub('Top 25 partners con saldo abierto actual en Odoo')
    top = sorted(by_partner.items(), key=lambda x: abs(x[1]), reverse=True)[:25]
    for (at, pid, pname), bal in top:
        print('  [pid=%-6s] %-18s %-45s %15.2f' % (pid, at, pname[:45], bal))

# -*- coding: utf-8 -*-
# 01 - Auditoría detallada de los 3 pagos manuales de referencia (RE-X 0001-00000004/5/6)
company = get_company()
h('01 - AUDITORÍA DE LOS 3 PAGOS MANUALES (%s)' % company.name)

Pay = env['account.payment'].with_company(company)

sub('Resumen global de account.payment por diario y estado')
for j in env['account.journal'].with_company(company).search([
    ('company_id', '=', company.id), ('type', 'in', ['bank', 'cash'])
]):
    ps = Pay.search([('company_id', '=', company.id), ('journal_id', '=', j.id)])
    if not ps:
        continue
    by_st = {}
    for p in ps:
        by_st[p.state] = by_st.get(p.state, 0) + 1
    print('  [id=%-3s] %-6s %-35s -> %s (sum=%.2f)' % (
        j.id, j.code, j.name[:35], by_st, sum(ps.mapped('amount'))))

sub('Búsqueda de los 3 pagos manuales')
targets = Pay.search([
    ('company_id', '=', company.id),
    '|', '|',
    ('name', 'in', ['RE-X 0001-00000004', 'RE-X 0001-00000005', 'RE-X 0001-00000006']),
    ('move_id.name', 'in', ['RE-X 0001-00000004', 'RE-X 0001-00000005', 'RE-X 0001-00000006']),
    ('state', '!=', 'draft'),
], order='id')

print('Pagos encontrados: %s -> %s' % (len(targets), targets.mapped('name')))

for p in targets:
    sub('PAGO id=%s | name=%s | move=%s' % (p.id, p.name, p.move_id.name if p.move_id else None))
    dump(p, prefixes=['l10n_'], names=[
        'name', 'state', 'payment_type', 'partner_type', 'partner_id',
        'journal_id', 'payment_method_line_id', 'payment_method_code',
        'destination_account_id', 'outstanding_account_id',
        'amount', 'date', 'memo', 'move_id', 'is_internal_transfer',
        'receiptbook_id', 'force_amount_company_currency',
    ])

    if p.move_id:
        m = p.move_id
        print('\n  [Asiento contable] id=%s name=%s state=%s date=%s journal=%s' % (
            m.id, m.name, m.state, m.date, m.journal_id.code))
        for ml in m.line_ids.sorted('id'):
            print('    ml_id=%-6s acc=%-14s %-38s type=%-18s partner=%-30s deb=%14.2f cre=%14.2f res=%14.2f rec=%s' % (
                ml.id,
                ml.account_id.code,
                (ml.account_id.name or '')[:38],
                ml.account_id.account_type,
                (ml.partner_id.name or '<False>')[:30],
                ml.debit, ml.credit, ml.amount_residual, ml.reconciled,
            ))

    if has_field('account.payment', 'l10n_latam_new_check_ids') and p.l10n_latam_new_check_ids:
        print('\n  [Cheques l10n_latam.check vinculados]')
        for c in p.l10n_latam_new_check_ids:
            dump(c, prefixes=[''], names=None)

    print('\n  [Chatter del pago]')
    chatter(p)
    if p.move_id:
        print('\n  [Chatter del asiento]')
        chatter(p.move_id)

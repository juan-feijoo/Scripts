# -*- coding: utf-8 -*-
# 02 - Relevamiento de pagos (account.payment) y conciliaciones parciales/totales
company = get_company()
h('02 - PAGOS Y CONCILIACIONES EN ODOO (%s)' % company.display_name)

payments = env['account.payment'].with_company(company).search([
    ('company_id', '=', company.id),
], order='date, id')

sub('Todos los registros en account.payment: %s' % len(payments))
has_memo = has_field('account.payment', 'memo')
has_ref = has_field('account.payment', 'ref')
has_move = has_field('account.payment', 'move_id')

print('PAY_HDR\tpay_id\tname\tstate\tdate\tpayment_type\tpartner_type\tpartner_id\tpartner_vat\tpartner_name\t'
      'amount\tcurrency\tjournal\tmemo_or_ref\tmove_id\tmove_name\tcreate_date\tcreate_uid')
for pay in payments:
    memo_val = pay.memo if has_memo else (pay.ref if has_ref else '')
    mv = pay.move_id if has_move else False
    p = pay.partner_id
    print('PAY_ROW\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.2f\t%s\t%s\t%s\t%s\t%s\t%s\t%s' % (
        pay.id,
        clean_tsv(pay.name),
        clean_tsv(pay.state),
        clean_tsv(pay.date),
        clean_tsv(pay.payment_type),
        clean_tsv(pay.partner_type),
        p.id or '',
        clean_tsv(p.vat),
        clean_tsv(p.name),
        pay.amount,
        clean_tsv(pay.currency_id.name),
        clean_tsv(pay.journal_id.name),
        clean_tsv(memo_val),
        mv.id if mv else '',
        clean_tsv(mv.name if mv else ''),
        clean_tsv(pay.create_date),
        clean_tsv(pay.create_uid.name),
    ))
    dump(pay, prefixes=['l10n_', 'x_'], names=['id', 'name', 'state', 'reconciled_invoice_ids', 'reconciled_bill_ids', 'reconciled_statement_line_ids'])

sub('Conciliaciones parciales (account.partial.reconcile) de la compañía')
partials = env['account.partial.reconcile'].search([
    ('company_id', '=', company.id),
], order='id')
print('Total account.partial.reconcile: %s' % len(partials))
print('PARTIAL_HDR\tpr_id\tamount\tmax_date\tfull_rec_id\t'
      'debit_line_id\tdebit_move_id\tdebit_move_name\tdebit_move_type\tdebit_move_ref\tdebit_partner_id\tdebit_partner_vat\tdebit_partner_name\tdebit_label\tdebit_line_amt\t'
      'credit_line_id\tcredit_move_id\tcredit_move_name\tcredit_move_type\tcredit_move_ref\tcredit_partner_id\tcredit_partner_vat\tcredit_partner_name\tcredit_label\tcredit_line_amt')
for pr in partials:
    dl = pr.debit_move_id
    cl = pr.credit_move_id
    dm = dl.move_id
    cm = cl.move_id
    dp = dl.partner_id
    cp = cl.partner_id
    print('PARTIAL_ROW\t%s\t%.2f\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.2f\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.2f' % (
        pr.id,
        pr.amount,
        clean_tsv(pr.max_date),
        pr.full_reconcile_id.id if pr.full_reconcile_id else '',
        dl.id, dm.id, clean_tsv(dm.name), clean_tsv(dm.move_type), clean_tsv(dm.ref),
        dp.id or '', clean_tsv(dp.vat), clean_tsv(dp.name), clean_tsv(dl.name), dl.debit,
        cl.id, cm.id, clean_tsv(cm.name), clean_tsv(cm.move_type), clean_tsv(cm.ref),
        cp.id or '', clean_tsv(cp.vat), clean_tsv(cp.name), clean_tsv(cl.name), cl.credit,
    ))

env.cr.rollback()

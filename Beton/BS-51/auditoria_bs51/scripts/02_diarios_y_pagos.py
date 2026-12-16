# -*- coding: utf-8 -*-
# 02 - Diarios contables, métodos de pago, movimientos y referencias cruzadas

company = get_company()
h('02 - TODOS LOS DIARIOS DE %s (id=%s) (incluyendo archivados)' % (company.name, company.id))
journals = env['account.journal'].with_context(active_test=False).search(
    company_domain('account.journal', company), order='type, sequence, id'
)
print('Total diarios encontrados: %s' % len(journals))

for j in journals:
    j_ctx = j.with_company(company)
    use_docs = fmt(j_ctx, 'l10n_latam_use_documents') if has_field('account.journal', 'l10n_latam_use_documents') else 'N/A'
    pos_num = fmt(j_ctx, 'l10n_ar_afip_pos_number') if has_field('account.journal', 'l10n_ar_afip_pos_number') else 'N/A'
    pos_sys = fmt(j_ctx, 'l10n_ar_afip_pos_system') if has_field('account.journal', 'l10n_ar_afip_pos_system') else 'N/A'
    sub('Journal [id=%s] %s | code=%s | type=%s | active=%s' % (j.id, j.name, j.code, j.type, j.active))
    print('  use_docs=%s | afip_pos_number=%s | afip_pos_system=%s' % (use_docs, pos_num, pos_sys))
    dump(j_ctx, prefixes=['l10n_', 'default_', 'suspense_', 'profit_', 'loss_', 'refund_', 'payment_', 'restrict_', 'check_'],
         names=['currency_id', 'company_id', 'bank_account_id', 'sequence_override_regex', 'invoice_reference_type', 'invoice_reference_model'])

    # Conteo de asientos por estado
    moves = env['account.move'].with_context(active_test=False).search([('journal_id', '=', j.id)])
    by_state = {}
    for m in moves:
        k = '%s/%s' % (m.move_type, m.state)
        by_state[k] = by_state.get(k, 0) + 1
    print('  account.move total=%s | detalle=%s' % (len(moves), by_state))

    if 'account.payment' in env:
        pay_cnt = env['account.payment'].with_context(active_test=False).search_count([('journal_id', '=', j.id)])
        print('  account.payment total=%s' % pay_cnt)

    # Líneas de métodos de pago (inbound / outbound)
    for field_name in ('inbound_payment_method_line_ids', 'outbound_payment_method_line_ids'):
        if has_field('account.journal', field_name):
            lines = j_ctx[field_name]
            if lines:
                print('  %s (%s):' % (field_name, len(lines)))
                for ln in lines:
                    p_acc = fmt(ln, 'payment_account_id') if has_field('account.payment.method.line', 'payment_account_id') else 'N/A'
                    pm = fmt(ln, 'payment_method_id') if has_field('account.payment.method.line', 'payment_method_id') else 'N/A'
                    print('    - [id=%s] name=%r | method=%s | account=%s' % (ln.id, ln.name, pm, p_acc))

h('02B - DIARIOS DE OTRAS COMPAÑÍAS / SIN COMPAÑÍA (referencia rápida)')
other_j = env['account.journal'].with_context(active_test=False).search([('company_id', '!=', company.id)], order='company_id, id')
for j in other_j:
    print('  [id=%s] comp=%s | %s (%s) type=%s active=%s' % (
        j.id, j.company_id.name, j.name, j.code, j.type, j.active
    ))

h('02C - REFERENCIAS A DIARIOS DE %s EN OTROS MODELOS' % company.name)
j_ids = set(journals.ids)

if 'crm.team' in env:
    sub('crm.team')
    teams = env['crm.team'].with_context(active_test=False).search([])
    for t in teams:
        dump(t, names=['name', 'company_id', 'active', 'journal_id', 'invoiced_target'])

if 'pos.config' in env:
    sub('pos.config & pos.payment.method')
    for pc in env['pos.config'].with_context(active_test=False).search(company_domain('pos.config', company)):
        dump(pc, names=['name', 'company_id', 'active', 'journal_id', 'invoice_journal_id', 'payment_method_ids'])
    for pm in env['pos.payment.method'].with_context(active_test=False).search(company_domain('pos.payment.method', company)):
        dump(pm, names=['name', 'company_id', 'active', 'journal_id', 'outstanding_account_id', 'receivable_account_id', 'is_cash_count'])

sub('ir.default apuntando a diarios o compañías')
defs = env['ir.default'].search([('company_id', 'in', [company.id, False])], order='id')
for d in defs:
    print('  [id=%s] comp=%s field=%s.%s user=%s json=%s' % (
        d.id, d.company_id.name if d.company_id else False,
        d.field_id.model, d.field_id.name, d.user_id.login if d.user_id else False, d.json_value
    ))

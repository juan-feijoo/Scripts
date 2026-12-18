# -*- coding: utf-8 -*-
# 02 - Métodos de pago, cuentas configuradas y MRO de account.payment (solo lectura)
company = get_company()
h('02 - CONFIGURACIÓN DE CUENTAS Y MRO DE ACCOUNT.PAYMENT (%s)' % company.name)

sub('Cuentas de métodos de pago en CSH2 y BNK3')
for code in ('CSH2', 'BNK3'):
    j = env['account.journal'].with_company(company).search([
        ('company_id', '=', company.id), ('code', '=', code)], limit=1)
    if not j:
        continue
    print('  Diario [%s] %s - %s | default_account=%s (%s)' % (
        j.id, j.code, j.name,
        j.default_account_id.code if j.default_account_id else None,
        j.default_account_id.name if j.default_account_id else None))
    for dir_label, lines in [('inbound', j.inbound_payment_method_line_ids),
                             ('outbound', j.outbound_payment_method_line_ids)]:
        for l in lines:
            print('    %-8s [id=%-3s] %-30s code=%-25s payment_account=%s (%s)' % (
                dir_label, l.id, l.name, l.code,
                l.payment_account_id.code if l.payment_account_id else None,
                l.payment_account_id.name if l.payment_account_id else None))

sub('Cuenta puente 6.0.0.00.030 y cuenta 1.1.1.01.002')
for acode in ('6.0.0.00.030', '1.1.1.01.002', '1.1.1.02.003', '1.1.1.02.004', '1.1.1.02.008', '2.1.1.01.020'):
    a = env['account.account'].with_company(company).search([('code', '=', acode)], limit=1)
    print('  %-14s -> id=%s | %s | type=%s | rec=%s' % (
        acode, a.id if a else None, a.name if a else None,
        a.account_type if a else None, a.reconcile if a else None))

sub('Campos clave de account.payment y MRO (overrides)')
method_sources('account.payment', [
    'action_post',
    'action_draft',
    '_compute_destination_account_id',
    '_compute_outstanding_account_id',
    '_prepare_move_line_default_vals',
    '_synchronize_to_moves',
    '_synchronize_from_moves',
], only_custom=False)

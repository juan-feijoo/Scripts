# -*- coding: utf-8 -*-
# 04 - Relevamiento de cuentas contables y padrón de contactos (res.partner) para mapeo exacto por CUIT
company = get_company()
h('04 - PLAN DE CUENTAS Y CONTACTOS EN ODOO (%s)' % company.display_name)

# Plan de cuentas compatible con Odoo 17 (company_id) y Odoo 18+ (company_ids)
if has_field('account.account', 'company_ids'):
    acc_domain = [('company_ids', 'in', [company.id])]
elif has_field('account.account', 'company_id'):
    acc_domain = [('company_id', '=', company.id)]
else:
    acc_domain = []

accounts = env['account.account'].with_company(company).search(acc_domain, order='code')
sub('Cuentas contables de la compañía: %s' % len(accounts))
print('ACC_HDR\tid\tcode\tname\taccount_type\treconcile')
for a in accounts:
    atype = a.account_type if has_field('account.account', 'account_type') else ''
    print('ACC_ROW\t%s\t%s\t%s\t%s\t%s' % (
        a.id,
        clean_tsv(a.code),
        clean_tsv(a.name),
        clean_tsv(atype),
        a.reconcile,
    ))

# Diarios de la compañía
journals = env['account.journal'].with_company(company).search([('company_id', '=', company.id)], order='type, id')
sub('Diarios contables: %s' % len(journals))
for j in journals:
    print('JRN_ROW\t%s\t%s\t%s\t%s' % (j.id, clean_tsv(j.code), clean_tsv(j.type), clean_tsv(j.name)))

# Contactos comerciales (incluyendo inactivos por si acaso)
partners = env['res.partner'].with_context(active_test=False).search([
    '|', ('company_id', '=', False), ('company_id', '=', company.id),
    ('parent_id', '=', False),
], order='id')
sub('Contactos comerciales (parent_id=False): %s' % len(partners))
has_afip_resp = has_field('res.partner', 'l10n_ar_afip_responsibility_type_id')
has_id_type = has_field('res.partner', 'l10n_latam_identification_type_id')
print('PARTNER_HDR\tid\tactive\tvat\tid_type\tafip_resp\tref\tname')
for p in partners:
    idt = p.l10n_latam_identification_type_id.name if (has_id_type and p.l10n_latam_identification_type_id) else ''
    afip = p.l10n_ar_afip_responsibility_type_id.name if (has_afip_resp and p.l10n_ar_afip_responsibility_type_id) else ''
    print('PARTNER_ROW\t%s\t%s\t%s\t%s\t%s\t%s\t%s' % (
        p.id,
        p.active,
        clean_tsv(p.vat),
        clean_tsv(idt),
        clean_tsv(afip),
        clean_tsv(p.ref),
        clean_tsv(p.name),
    ))

# Saldos actuales agrupados por cuenta receivable/payable en estado posted
sub('Saldo contable actual en cuentas receivable / payable (moves posted)')
aml_rec_pay = env['account.move.line'].with_company(company).search([
    ('company_id', '=', company.id),
    ('parent_state', '=', 'posted'),
    ('account_id.account_type', 'in', ('asset_receivable', 'liability_payable')),
])
by_acc = {}
for l in aml_rec_pay:
    k = (l.account_id.id, l.account_id.code, l.account_id.name)
    cur = by_acc.setdefault(k, [0, 0.0, 0.0, 0.0])
    cur[0] += 1
    cur[1] += l.debit
    cur[2] += l.credit
    cur[3] += l.amount_residual
for k, vals in sorted(by_acc.items()):
    print('BAL_ACC\tid=%s\t%s %s\tlines=%s\tdebit=%.2f\tcredit=%.2f\tbalance=%.2f\tresidual=%.2f' % (
        k[0], k[1], k[2], vals[0], vals[1], vals[2], vals[1] - vals[2], vals[3]))

env.cr.rollback()

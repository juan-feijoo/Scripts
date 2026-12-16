# -*- coding: utf-8 -*-
# 01 - Entorno contable, localización, cuentas, diarios y bloqueos
company = get_company()
h('01 - ENTORNO CONTABLE (%s, id=%s)' % (company.name, company.id))

sub('Compañías y monedas')
for c in env['res.company'].search([]):
    print('  [%s] %s | currency=%s | country=%s' % (
        c.id, c.name, c.currency_id.name, c.country_id.code if c.country_id else None))

sub('Módulos localización / contabilidad / custom')
mods = env['ir.module.module'].search([
    ('state', '=', 'installed'),
    '|', ('name', '=like', 'l10n_%'),
    '|', ('name', 'in', ['account', 'account_accountant', 'account_followup', 'account_batch_payment']),
         ('author', 'not ilike', 'Odoo S.A.'),
], order='name')
for m in mods:
    print('  %-40s %-15s author=%s' % (m.name, m.latest_version, m.author))

sub('Configuración contable y fechas de bloqueo (company)')
dump(company,
     prefixes=['l10n_ar_', 'fiscalyear_', 'anglo_saxon', 'tax_'],
     names=[
         'currency_id', 'fiscalyear_lock_date', 'period_lock_date',
         'sale_lock_date', 'purchase_lock_date', 'hard_lock_date',
         'tax_lock_date', 'account_opening_move_id', 'account_opening_date',
         'account_opening_journal_id', 'chart_template',
     ])

sub('Cuentas por cobrar / pagar (asset_receivable, liability_payable)')
accs = env['account.account'].with_company(company).search([
    ('account_type', 'in', ['asset_receivable', 'liability_payable']),
], order='code')
for a in accs:
    if has_field('account.account', 'company_ids') and company not in a.company_ids:
        continue
    print('  [id=%s] %-12s %-45s type=%s reconcile=%s' % (
        a.id, a.code, a.name, a.account_type, a.reconcile))

sub('Cuentas candidatas a puente de apertura / migración')
open_accs = env['account.account'].with_company(company).search([
    '|', '|', '|', '|',
    ('name', 'ilike', 'apertura'),
    ('name', 'ilike', 'migrac'),
    ('name', 'ilike', 'puente'),
    ('name', 'ilike', 'inicial'),
    ('account_type', '=', 'equity_unaffected'),
], order='code')
for a in open_accs:
    if has_field('account.account', 'company_ids') and company not in a.company_ids:
        continue
    print('  [id=%s] %-12s %-45s type=%s reconcile=%s' % (
        a.id, a.code, a.name, a.account_type, a.reconcile))

sub('Diarios contables (general / sale / purchase)')
journals = env['account.journal'].with_company(company).search([
    ('company_id', '=', company.id),
    ('type', 'in', ['general', 'sale', 'purchase', 'bank', 'cash']),
], order='type, code')
for j in journals:
    latam_docs = j.l10n_latam_use_documents if has_field('account.journal', 'l10n_latam_use_documents') else None
    afip_ws = j.l10n_ar_afip_ws if has_field('account.journal', 'l10n_ar_afip_ws') else None
    pos_num = j.l10n_ar_afip_pos_number if has_field('account.journal', 'l10n_ar_afip_pos_number') else None
    print('  [id=%s] %-8s %-35s type=%-8s latam_docs=%-5s pos=%-5s ws=%s def_acc=%s' % (
        j.id, j.code, j.name[:35], j.type, latam_docs, pos_num, afip_ws,
        j.default_account_id.code if j.default_account_id else None))

sub('Tipos de documento LATAM disponibles (si l10n_latam_invoice_document)')
if 'l10n_latam.document.type' in env:
    dts = env['l10n_latam.document.type'].search([('active', '=', True)], order='code')
    for dt in dts[:50]:
        print('  [id=%s] code=%-5s prefix=%-10s internal_type=%-15s %s' % (
            dt.id, dt.code, dt.doc_code_prefix, dt.internal_type, dt.name))

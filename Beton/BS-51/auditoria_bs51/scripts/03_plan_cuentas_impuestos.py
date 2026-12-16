# -*- coding: utf-8 -*-
# 03 - Plan de cuentas, impuestos, posiciones fiscales, plazos de pago, secuencias y documentos

company = get_company()
h('03 - PLAN DE CUENTAS DE %s (id=%s)' % (company.name, company.id))
acc_dom = company_domain('account.account', company)
accounts = env['account.account'].with_context(active_test=False).with_company(company).search(acc_dom, order='code, id')
print('Total cuentas en %s: %s' % (company.name, len(accounts)))

by_type = {}
for a in accounts:
    by_type[a.account_type] = by_type.get(a.account_type, 0) + 1
print('Resumen por account_type: %s' % by_type)

sub('Listado de cuentas')
for a in accounts:
    rec_flag = 'R' if a.reconcile else '-'
    act_flag = a.active if has_field('account.account', 'active') else (not a.deprecated if has_field('account.account', 'deprecated') else True)
    c_info = ('comps=%s' % a.company_ids.ids) if has_field('account.account', 'company_ids') else ('comp=%s' % a.company_id.id)
    print('  [id=%-4s] %-14s %-55s %-22s %s act=%-5s %s' % (
        a.id, a.code, (a.name or '')[:55], a.account_type, rec_flag, act_flag, c_info
    ))

h('03B - IMPUESTOS (account.tax) DE %s' % company.name)
taxes = env['account.tax'].with_context(active_test=False).with_company(company).search(
    company_domain('account.tax', company), order='type_tax_use, sequence, id'
)
print('Total impuestos: %s' % len(taxes))
for t in taxes:
    afip_vat = fmt(t, 'l10n_ar_vat_afip_code') if has_field('account.tax', 'l10n_ar_vat_afip_code') else ''
    t_grp = t.tax_group_id.name if t.tax_group_id else False
    print('  [id=%-4s] %-38s use=%-8s type=%-8s amt=%-8s act=%-5s grp=%-18s vat_afip=%s' % (
        t.id, (t.name or '')[:38], t.type_tax_use, t.amount_type, t.amount, t.active, t_grp, afip_vat
    ))

h('03C - POSICIONES FISCALES (account.fiscal.position)')
fps = env['account.fiscal.position'].with_context(active_test=False).search(
    company_domain('account.fiscal.position', company), order='sequence, id'
)
print('Total posiciones fiscales: %s' % len(fps))
for fp in fps:
    dump(fp, prefixes=['l10n_'], names=['name', 'active', 'auto_apply', 'company_id', 'tax_ids', 'account_ids'])

h('03D - TÉRMINOS DE PAGO (account.payment.term)')
pts = env['account.payment.term'].with_context(active_test=False).search(
    company_domain('account.payment.term', company, include_shared=True), order='company_id, sequence, id'
)
for pt in pts:
    print('  [id=%-4s] comp=%-15s active=%-5s name=%s' % (
        pt.id, pt.company_id.name if pt.company_id else 'GLOBAL', pt.active, pt.name
    ))

h('03E - TIPOS DE DOCUMENTO (l10n_latam.document.type) RELEVANTES')
if 'l10n_latam.document.type' in env:
    dts = env['l10n_latam.document.type'].with_context(active_test=False).search([
        '|', ('country_id.code', '=', 'AR'), ('country_id', '=', False)
    ], order='code, id')
    print('Total document types AR/global: %s (activos=%s)' % (len(dts), len(dts.filtered('active'))))
    for dt in dts.filtered('active'):
        prefix = getattr(dt, 'doc_code_prefix', False)
        internal = getattr(dt, 'internal_type', False)
        print('  [id=%-4s] code=%-5s prefix=%-10s internal=%-15s name=%s' % (
            dt.id, dt.code, prefix, internal, dt.name
        ))

h('03F - SECUENCIAS DE %s (ir.sequence)' % company.name)
seqs = env['ir.sequence'].with_context(active_test=False).search([('company_id', '=', company.id)], order='code, id')
print('Total secuencias de %s: %s' % (company.name, len(seqs)))
for s in seqs:
    print('  [id=%-4s] code=%-30s prefix=%-15s next=%-6s pad=%-2s active=%-5s name=%s' % (
        s.id, s.code or '-', s.prefix or '', s.number_next, s.padding, s.active, s.name
    ))

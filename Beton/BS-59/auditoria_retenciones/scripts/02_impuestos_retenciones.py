# -*- coding: utf-8 -*-
# 02 - Listado completo de account.tax y account.tax.group (activos + archivados)

h('02 - CAMPOS l10n_ar / withholding EN account.tax')
tax_fields = sorted(f for f in env['account.tax']._fields
                    if any(k in f for k in ('l10n_', 'withholding', 'padron', 'aliquot', 'regimen', 'threshold', 'scale', 'tax_type', 'code', 'state')))
print(', '.join(tax_fields))

h('02B - GRUPOS DE IMPUESTOS (account.tax.group)')
for g in env['account.tax.group'].with_context(active_test=False).search([], order='company_id, id'):
    extra = []
    for f in ('l10n_ar_tribute_afip_code', 'l10n_ar_vat_afip_code', 'country_id', 'tax_payable_account_id', 'tax_receivable_account_id'):
        if has_field('account.tax.group', f) and g[f]:
            extra.append('%s=%s' % (f, fmt(g, f)))
    print('  id=%-4s | comp=%-25s | name=%-35s | %s' % (
        g.id, g.company_id.name if g.company_id else '-', g.name, ' | '.join(extra)))

h('02C - TODOS LOS IMPUESTOS (activos e inactivos) CON DETALLE')
Tax = env['account.tax'].with_context(active_test=False)
all_taxes = Tax.search([], order='company_id, active desc, type_tax_use, id')
print('Total account.tax: %s (activos: %s, archivados: %s)' % (
    len(all_taxes),
    len(all_taxes.filtered('active')),
    len(all_taxes.filtered(lambda t: not t.active)),
))

interesting_fields = [
    'active', 'company_id', 'name', 'description', 'type_tax_use', 'amount_type', 'amount',
    'tax_group_id', 'price_include', 'include_base_amount', 'country_id',
    'l10n_ar_tax_type', 'l10n_ar_state_id', 'l10n_ar_code', 'l10n_ar_withholding_payment_type',
    'l10n_ar_non_taxable_amount', 'l10n_ar_minimum_threshold', 'l10n_ar_scale_id',
    'l10n_ar_withholding_sequence_id', 'l10n_ar_type_tax_use', 'l10n_ar_tribute_afip_code',
    'l10n_ar_vat_afip_code', 'l10n_ar_withholding_aliquot_source',
]
present_fields = [f for f in interesting_fields if has_field('account.tax', f)]
# Agregar cualquier otro campo custom/withholding/padron presente
for f in tax_fields:
    if f not in present_fields and f not in ('company_id', 'name'):
        present_fields.append(f)

for t in all_taxes:
    # Filtrar para mostrar todos si son <= 250, o marcar claramente
    tag = 'ACT' if t.active else 'ARC'
    print('\n[%s] id=%-4s | comp=%-20s | use=%-10s | grp=%-28s | amt=%s (%s) | %s' % (
        tag, t.id, (t.company_id.name or '')[:20], t.type_tax_use or '',
        (t.tax_group_id.name or '')[:28], t.amount, t.amount_type, t.name))
    extras = []
    for f in present_fields:
        if f in ('active', 'company_id', 'name', 'type_tax_use', 'amount_type', 'amount', 'tax_group_id', 'country_id'):
            continue
        val = t[f]
        if val:
            extras.append('%s=%s' % (f, fmt(t, f, max_len=80)))
    if extras:
        print('      ' + ' | '.join(extras))

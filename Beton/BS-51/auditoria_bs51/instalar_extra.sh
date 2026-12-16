#!/bin/bash
mkdir -p ~/tmp/auditoria_bs51/scripts && cd ~/tmp/auditoria_bs51
cat > ~/tmp/auditoria_bs51/scripts/06_detalle_99_y_custom.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 06 - Detalle de 99 - PRUEBA, talonarios de recibo, moves en CMP/CMPV y módulo custom beton_planilla_facturacion
import glob

h('06 - DETALLE DE COMPAÑÍA 99 - PRUEBA (id=2)')
c99 = env['res.company'].with_context(active_test=False).search([('id', '=', 2)])
if c99:
    c99_ctx = c99.with_company(c99)
    dump(c99_ctx, names=[
        'id', 'name', 'active', 'parent_id', 'root_id', 'legal_entity_root_id',
        'chart_template', 'currency_id', 'country_id', 'vat',
        'l10n_ar_afip_responsibility_type_id', 'use_payment_pro', 'use_receiptbook',
        'account_sale_tax_id', 'account_purchase_tax_id', 'income_account_id', 'expense_account_id',
        'user_ids',
    ])
    for m in ('account.journal', 'account.move', 'account.payment', 'sale.order', 'purchase.order', 'stock.warehouse', 'product.pricelist'):
        if m in env and has_field(m, 'company_id'):
            cnt = env[m].with_context(active_test=False).search_count([('company_id', '=', c99.id)])
            print('  %-20s en id=2: %s' % (m, cnt))
else:
    print('  No existe company id=2')

h('06B - MOVES EN DIARIOS CMP (51) Y CMPV (54)')
for jid in (51, 54):
    j = env['account.journal'].with_context(active_test=False).browse(jid)
    if not j.exists():
        continue
    sub('Journal %s (id=%s) | shared_to_branches=%s' % (
        j.name, j.id, fmt(j, 'shared_to_branches') if has_field('account.journal', 'shared_to_branches') else 'N/A'
    ))
    for m in env['account.move'].with_context(active_test=False).search([('journal_id', '=', j.id)], order='id'):
        dt = m.l10n_latam_document_type_id.display_name if has_field('account.move', 'l10n_latam_document_type_id') and m.l10n_latam_document_type_id else False
        print('  [id=%s] name=%r type=%s state=%s date=%s partner=%s doc_type=%s total=%s' % (
            m.id, m.name, m.move_type, m.state, m.date, m.partner_id.name, dt, m.amount_total
        ))

if has_field('account.journal', 'shared_to_branches'):
    h('06C - shared_to_branches EN DIARIOS DE BETON SRL')
    for j in env['account.journal'].with_context(active_test=False).search([('company_id', '=', 1)], order='type, id'):
        print('  [id=%-3s] %-45s type=%-10s shared_to_branches=%s' % (
            j.id, j.name[:45], j.type, j.shared_to_branches
        ))

h('06D - TALONARIOS DE RECIBO (account.payment.receiptbook) Y GRUPOS DE DIARIO')
for model in ('account.payment.receiptbook', 'account.journal.group'):
    if model in env:
        sub(model)
        for r in env[model].with_context(active_test=False).search([]):
            dump(r, prefixes=[''], names=None)

h('06E - CUSTOMIZACIONES (beton_planilla_facturacion y studio_customization)')
for path in sorted(glob.glob('/home/odoo/src/user/**/beton_planilla_facturacion/**/*.py', recursive=True)):
    sub(path)
    with open(path, 'r', encoding='utf-8', errors='replace') as fh:
        print(fh.read()[:3000])

sub('ir.model.data de studio_customization')
smd = env['ir.model.data'].search([('module', '=', 'studio_customization')], order='model, id')
for d in smd:
    print('  %-30s res_id=%-5s name=%s' % (d.model, d.res_id, d.name))
__EOF_AUDIT__
echo "exec(open('scripts/_lib.py').read()); exec(open('scripts/06_detalle_99_y_custom.py').read())" | odoo-bin shell -d $PGDATABASE --no-http --log-level=warn > 06_detalle_99_y_custom.txt 2>&1
cat 06_detalle_99_y_custom.txt

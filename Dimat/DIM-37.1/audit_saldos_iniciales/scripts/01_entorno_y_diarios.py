# -*- coding: utf-8 -*-
# 01 - Compañías, configuración contable, fechas de cierre y diarios
h('01 - ENTORNO, COMPAÑÍAS Y DIARIOS (CUTOFF=%s)' % CUTOFF_DATE)

import odoo
print('Odoo release: %s' % (getattr(odoo.release, 'version', '?')))
print('DB: %s' % env.cr.dbname)

companies = get_companies()
for c in companies:
    sub('Compañía: %s (id=%s)' % (c.name, c.id))
    dump(c, names=[
        'name', 'vat', 'currency_id', 'chart_template',
        'fiscalyear_last_month', 'fiscalyear_last_day',
        'fiscalyear_lock_date', 'hard_lock_date', 'sale_lock_date', 'purchase_lock_date',
        'tax_lock_date', 'account_opening_date', 'account_opening_move_id',
        'transfer_account_id', 'income_currency_exchange_account_id', 'expense_currency_exchange_account_id',
        'l10n_ar_afip_responsibility_type_id',
    ])

    sub('Diarios (%s)' % c.name)
    journals = env['account.journal'].with_company(c).with_context(active_test=False).search(
        [('company_id', '=', c.id)], order='type, code, id'
    )
    print('%-5s %-8s %-12s %-6s %-35s %-15s %s' % (
        'ID', 'CODE', 'TYPE', 'ACT', 'NAME', 'DEF_ACC_CODE', 'DEF_ACC_NAME'
    ))
    for j in journals:
        da = j.default_account_id
        print('%-5s %-8s %-12s %-6s %-35s %-15s %s' % (
            j.id, j.code or '', j.type or '', j.active,
            (j.name or '')[:34],
            acc_code(da, c) if da else '-',
            (da.name or '')[:40] if da else '-'
        ))

# -*- coding: utf-8 -*-
# 02 - Plan de cuentas por compañía
h('02 - PLAN DE CUENTAS')

Account = env['account.account'].with_context(active_test=False)
for c in get_companies():
    sub('Plan de cuentas: %s (id=%s)' % (c.name, c.id))
    domain = [('company_ids', 'in', [c.id])] if has_field('account.account', 'company_ids') else [('company_id', '=', c.id)]
    accs = Account.with_company(c).search(domain)
    rows = []
    for a in accs:
        code = acc_code(a, c)
        active = a.active if has_field('account.account', 'active') else (not a.deprecated if has_field('account.account', 'deprecated') else True)
        rows.append((code, a.id, a.name or '', a.account_type or '', a.reconcile, active))
    rows.sort(key=lambda r: (r[0], r[1]))
    print('Total cuentas: %d' % len(rows))
    print('%-16s %-6s %-22s %-6s %-6s %s' % ('CODE', 'ID', 'TYPE', 'RECON', 'ACT', 'NAME'))
    for code, aid, name, atype, recon, active in rows:
        print('%-16s %-6s %-22s %-6s %-6s %s' % (code, aid, atype, recon, active, name))

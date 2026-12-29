# -*- coding: utf-8 -*-
# 04 - Balance de Sumas y Saldos actual en Odoo (corte al 2026-12-17, posterior y borrador)
h('04 - SALDOS ACTUALES POR CUENTA EN ODOO (CUTOFF=%s)' % CUTOFF_DATE)

def dump_tb(company, label, where_sql, params):
    sub('%s — %s' % (label, company.name))
    sql = """
        SELECT
            l.account_id,
            SUM(l.debit) AS debit,
            SUM(l.credit) AS credit,
            SUM(l.balance) AS balance,
            COUNT(*) AS cnt
        FROM account_move_line l
        JOIN account_move m ON m.id = l.move_id
        WHERE m.company_id = %s
          AND %s
        GROUP BY l.account_id
        HAVING ABS(SUM(l.debit)) > 0.0001 OR ABS(SUM(l.credit)) > 0.0001
        ORDER BY l.account_id
    """ % ('%s', where_sql)
    env.cr.execute(sql, tuple([company.id] + list(params)))
    raw = env.cr.fetchall()
    if not raw:
        print('  (sin movimientos)')
        return
    acc_map = {a.id: a for a in env['account.account'].with_context(active_test=False).with_company(company).browse([r[0] for r in raw if r[0]])}
    rows = []
    tot_d = tot_c = tot_b = 0.0
    for aid, deb, cred, bal, cnt in raw:
        a = acc_map.get(aid)
        code = acc_code(a, company) if a else '?'
        name = a.name if a else '?'
        atype = a.account_type if a else '?'
        rows.append((code, aid, name, atype, float(deb or 0), float(cred or 0), float(bal or 0), cnt))
        tot_d += float(deb or 0)
        tot_c += float(cred or 0)
        tot_b += float(bal or 0)
    rows.sort(key=lambda r: (r[0], r[1]))
    print('%-15s %-38s %-20s %6s %18s %18s %18s' % ('CODE', 'NAME', 'TYPE', 'LINES', 'DEBIT', 'CREDIT', 'BALANCE'))
    for code, aid, name, atype, deb, cred, bal, cnt in rows:
        print('%-15s %-38s %-20s %6d %18s %18s %18s' % (
            code, (name or '')[:37], (atype or '')[:19], cnt, fmt_amt(deb), fmt_amt(cred), fmt_amt(bal)
        ))
    print('-' * 138)
    print('%-15s %-38s %-20s %6s %18s %18s %18s' % (
        'TOTAL', '', '', '', fmt_amt(tot_d), fmt_amt(tot_c), fmt_amt(tot_b)
    ))

for c in get_companies():
    dump_tb(c, 'A) POSTED <= %s' % CUTOFF_DATE, "m.state = 'posted' AND m.date <= %s", [CUTOFF_DATE])
    dump_tb(c, 'B) POSTED > %s' % CUTOFF_DATE, "m.state = 'posted' AND m.date > %s", [CUTOFF_DATE])
    dump_tb(c, 'C) DRAFT (todas las fechas)', "m.state = 'draft'", [])

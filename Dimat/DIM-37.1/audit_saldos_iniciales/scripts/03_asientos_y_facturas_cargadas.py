# -*- coding: utf-8 -*-
# 03 - Resumen de movimientos contables (account.move) y pagos
h('03 - RESUMEN DE ASIENTOS, FACTURAS Y PAGOS')

for c in get_companies():
    sub('Resumen account.move por tipo/estado/diario: %s (id=%s)' % (c.name, c.id))
    env.cr.execute("""
        SELECT
            m.move_type,
            m.state,
            j.code AS journal_code,
            j.name AS journal_name,
            COUNT(*) AS cnt,
            MIN(m.date) AS min_date,
            MAX(m.date) AS max_date,
            COALESCE(SUM(m.amount_total_signed), 0) AS total_signed
        FROM account_move m
        LEFT JOIN account_journal j ON j.id = m.journal_id
        WHERE m.company_id = %s
        GROUP BY m.move_type, m.state, j.code, j.name
        ORDER BY m.move_type, m.state, j.code
    """, (c.id,))
    print('%-14s %-9s %-8s %-30s %6s %-12s %-12s %18s' % (
        'MOVE_TYPE', 'STATE', 'JCODE', 'JNAME', 'CANT', 'MIN_DATE', 'MAX_DATE', 'TOTAL_SIGNED'
    ))
    for mt, st, jc, jn, cnt, mind, maxd, tot in env.cr.fetchall():
        jname_s = str(jn.get('es_AR') or jn.get('en_US') or list(jn.values())[0]) if isinstance(jn, dict) and jn else str(jn or '')
        print('%-14s %-9s %-8s %-30s %6d %-12s %-12s %18s' % (
            mt or '', st or '', jc or '', jname_s[:29], cnt, str(mind), str(maxd), fmt_amt(tot)
        ))

    sub('Listado de TODOS los asientos manuales/varios (move_type = entry): %s' % c.name)
    entries = env['account.move'].search(
        [('company_id', '=', c.id), ('move_type', '=', 'entry')],
        order='date, id'
    )
    print('Total entries: %d' % len(entries))
    for m in entries[:200]:
        total_d = sum(m.line_ids.mapped('debit'))
        total_c = sum(m.line_ids.mapped('credit'))
        has_pay = bool(getattr(m, 'payment_id', False) or getattr(m, 'origin_payment_id', False))
        tag = ' [PAGO]' if has_pay else ''
        print('id=%-6d fecha=%-10s est=%-7s diario=%-6s nro=%-22s lines=%-4d deb=%16s cred=%16s uid=%-20s ref=%s%s' % (
            m.id, str(m.date), m.state, m.journal_id.code or '',
            (m.name or '')[:22], len(m.line_ids), fmt_amt(total_d), fmt_amt(total_c),
            (m.create_uid.login or m.create_uid.name or '')[:20],
            (m.ref or '')[:60], tag
        ))
    if len(entries) > 200:
        print('... (%d entries más omitidos)' % (len(entries) - 200))

    sub('Resumen account.payment: %s' % c.name)
    if 'account.payment' in env:
        env.cr.execute("""
            SELECT p.payment_type, p.partner_type, p.state, j.code, COUNT(*), MIN(p.date), MAX(p.date), COALESCE(SUM(p.amount), 0)
            FROM account_payment p
            LEFT JOIN account_journal j ON j.id = p.journal_id
            WHERE p.company_id = %s
            GROUP BY p.payment_type, p.partner_type, p.state, j.code
            ORDER BY p.payment_type, p.partner_type, p.state, j.code
        """, (c.id,)) if has_field('account.payment', 'company_id') else None
        if has_field('account.payment', 'company_id'):
            rows = env.cr.fetchall()
            if not rows:
                print('  (sin pagos)')
            for pt, prt, st, jc, cnt, mind, maxd, tot in rows:
                print('  type=%-10s partner=%-10s state=%-10s journal=%-8s cnt=%-5d min=%s max=%s sum=%s' % (
                    pt or '', prt or '', st or '', jc or '', cnt, mind, maxd, fmt_amt(tot)
                ))

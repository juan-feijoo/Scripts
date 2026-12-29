# -*- coding: utf-8 -*-
# 05 - Detalle de los asientos manuales NO ligados a pagos (especialmente los 4 asientos de facturas de proveedores)
#      y verificación de conciliaciones parciales / saldos abiertos por partner
h('05 - DETALLE ASIENTOS NO-PAGO Y CONTRAPARTIDAS / SALDOS ABIERTOS')

for c in get_companies():
    sub('Asientos move_type=entry SIN pago (detalle por cuenta): %s' % c.name)
    domain = [('company_id', '=', c.id), ('move_type', '=', 'entry')]
    entries = env['account.move'].search(domain, order='date, id')
    non_pay = []
    for m in entries:
        is_pay = bool(getattr(m, 'payment_id', False) or getattr(m, 'origin_payment_id', False))
        # también chequear si tiene statement_line_id
        is_st = bool(getattr(m, 'statement_line_id', False))
        if not is_pay and not is_st:
            non_pay.append(m)

    print('Total entries no-pago / no-extracto: %d' % len(non_pay))
    for m in non_pay:
        sub('MOVE id=%d | %s | fecha=%s | state=%s | diario=%s | ref=%s | create_uid=%s | create_date=%s' % (
            m.id, m.name, m.date, m.state, m.journal_id.code, m.ref or '',
            m.create_uid.login or m.create_uid.name, m.create_date
        ))
        print('  Total líneas: %d' % len(m.line_ids))
        # Resumen agrupado por cuenta
        by_acc = {}
        for l in m.line_ids:
            k = (acc_code(l.account_id, c), l.account_id.id, l.account_id.name or '', l.account_id.account_type or '')
            if k not in by_acc:
                by_acc[k] = [0, 0.0, 0.0, 0.0, set()]
            by_acc[k][0] += 1
            by_acc[k][1] += l.debit
            by_acc[k][2] += l.credit
            by_acc[k][3] += l.amount_residual
            if l.partner_id:
                by_acc[k][4].add(l.partner_id.id)
        print('  %-15s %-38s %-20s %5s %5s %18s %18s %18s' % (
            'CODE', 'ACCOUNT', 'TYPE', 'LINES', 'PARTN', 'DEBIT', 'CREDIT', 'RESIDUAL'
        ))
        for (code, aid, aname, atype), (cnt, deb, cred, res, pids) in sorted(by_acc.items()):
            print('  %-15s %-38s %-20s %5d %5d %18s %18s %18s' % (
                code, aname[:37], atype[:19], cnt, len(pids), fmt_amt(deb), fmt_amt(cred), fmt_amt(res)
            ))

        # Si son pocas líneas, mostrar muestra
        sample = m.line_ids.sorted(lambda l: (acc_code(l.account_id, c), l.id))[:15]
        print('  Muestra primeras %d líneas:' % len(sample))
        for l in sample:
            print('    lid=%-7d acc=%-12s partner=%-28s deb=%15s cred=%15s res=%15s rec=%-5s name=%s' % (
                l.id, acc_code(l.account_id, c),
                (l.partner_id.name or '-')[:27],
                fmt_amt(l.debit), fmt_amt(l.credit), fmt_amt(l.amount_residual),
                l.reconciled, (l.name or '')[:45]
            ))
        # Verificar si alguna línea de este asiento ya está conciliada (pagos hechos!)
        reconciled_lines = m.line_ids.filtered(lambda l: l.matched_debit_ids or l.matched_credit_ids)
        if reconciled_lines:
            print('  ** Líneas CON conciliaciones (pagos/cruces aplicados): %d' % len(reconciled_lines))
            for rl in reconciled_lines[:10]:
                print('     lid=%d acc=%s partner=%s bal=%s res=%s' % (
                    rl.id, acc_code(rl.account_id, c), rl.partner_id.name or '-',
                    fmt_amt(rl.balance), fmt_amt(rl.amount_residual)
                ))

    sub('Top 20 cuentas por cobrar/pagar con saldo abierto (posted, todas las fechas): %s' % c.name)
    env.cr.execute("""
        SELECT
            l.account_id,
            m.move_type,
            COUNT(*) AS cnt,
            SUM(l.balance) AS balance,
            SUM(l.amount_residual) AS residual
        FROM account_move_line l
        JOIN account_move m ON m.id = l.move_id
        JOIN account_account a ON a.id = l.account_id
        WHERE m.company_id = %s
          AND m.state = 'posted'
          AND a.account_type IN ('asset_receivable', 'liability_payable')
          AND ABS(l.amount_residual) > 0.001
        GROUP BY l.account_id, m.move_type
        ORDER BY l.account_id, m.move_type
    """, (c.id,))
    rows = env.cr.fetchall()
    if not rows:
        print('  (sin saldos abiertos en CxC/CxP)')
    for aid, mt, cnt, bal, res in rows:
        a = env['account.account'].with_context(active_test=False).with_company(c).browse(aid)
        print('  acc=%-12s %-30s move_type=%-14s cnt=%-6d bal=%18s residual=%18s' % (
            acc_code(a, c), (a.name or '')[:29], mt, cnt, fmt_amt(bal), fmt_amt(res)
        ))

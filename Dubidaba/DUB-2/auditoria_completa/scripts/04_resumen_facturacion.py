# -*- coding: utf-8 -*-
h('04 - RESUMEN GENERAL DE FACTURACIÓN POR DIARIO, DOCUMENTO Y ESTADO')

companies = get_company()
Move = env['account.move']

for comp in companies:
    sub('Compañía: %s (id=%s)' % (comp.name, comp.id))
    moves = Move.search([
        ('company_id', '=', comp.id),
        ('move_type', 'in', ('out_invoice', 'out_refund')),
    ])
    summary = {}
    for m in moves:
        jname = m.journal_id.name
        dcode = m.l10n_latam_document_type_id.code or '-'
        has_cae = bool(m.l10n_ar_afip_auth_code) if has_field('account.move', 'l10n_ar_afip_auth_code') else False
        key = (jname, dcode, m.state, has_cae)
        cnt, tot = summary.get(key, (0, 0.0))
        summary[key] = (cnt + 1, tot + m.amount_total)

    print('  %-32s | %-5s | %-8s | %-7s | %6s | %14s' % ('Diario', 'Doc', 'Estado', 'ConCAE', 'Cant', 'Total'))
    print('  ' + '-' * 84)
    for (jname, dcode, st, has_cae), (cnt, tot) in sorted(summary.items()):
        print('  %-32s | %-5s | %-8s | %-7s | %6d | %14.2f' % (
            jname[:32], dcode, st, 'SI' if has_cae else 'NO', cnt, tot
        ))

# -*- coding: utf-8 -*-
h('01 - DIARIOS DE VENTA ELECTRÓNICOS Y ÚLTIMOS NÚMEROS ODOO VS ARCA')

companies = get_company()
print('Compañías encontradas: %s' % [(c.id, c.name, c.vat) for c in companies])

Move = env['account.move']
DocType = env['l10n_latam.document.type']

for comp in companies:
    sub('Compañía: %s (id=%s)' % (comp.name, comp.id))
    env_ar = comp.l10n_ar_afip_ws_environment if has_field('res.company', 'l10n_ar_afip_ws_environment') else '?'
    print('  Ambiente WS ARCA: %s' % env_ar)

    journals = env['account.journal'].with_company(comp).search([
        ('company_id', '=', comp.id),
        ('type', '=', 'sale'),
    ], order='id')

    for j in journals:
        use_docs = j.l10n_latam_use_documents if has_field('account.journal', 'l10n_latam_use_documents') else False
        pos_num = j.l10n_ar_afip_pos_number if has_field('account.journal', 'l10n_ar_afip_pos_number') else None
        pos_sys = j.l10n_ar_afip_pos_system if has_field('account.journal', 'l10n_ar_afip_pos_system') else None
        ws = j.l10n_ar_afip_ws if has_field('account.journal', 'l10n_ar_afip_ws') else None
        print('\n  Diario [%s] %s | use_docs=%s | PdV=%s | sistema=%s | ws=%s' % (
            j.id, j.name, use_docs, pos_num, pos_sys, ws))

        if not use_docs or not pos_num:
            continue

        # Últimos comprobantes en Odoo por tipo de documento
        posted = Move.search([
            ('journal_id', '=', j.id),
            ('state', '=', 'posted'),
            ('move_type', 'in', ('out_invoice', 'out_refund')),
        ])
        by_dt = {}
        for m in posted:
            dt = m.l10n_latam_document_type_id
            if not dt:
                continue
            by_dt.setdefault(dt, []).append(m)

        for dt, moves in sorted(by_dt.items(), key=lambda x: int(x[0].code or 0)):
            moves_sorted = sorted(moves, key=lambda r: (r.name or '', r.id))
            last_m = moves_sorted[-1]
            print('    Odoo -> DocType [%s] %s: %d comprobantes | último=%s (fecha=%s, CAE=%s)' % (
                dt.code, dt.name, len(moves), last_m.name, last_m.invoice_date,
                last_m.l10n_ar_afip_auth_code if has_field('account.move', 'l10n_ar_afip_auth_code') else '?'))

        # Consulta en vivo a ARCA si es WSFE
        if ws == 'wsfe':
            def _check_arca():
                conn = comp._l10n_ar_get_connection('wsfe')
                client, auth = conn._get_client()[:2]
                # Consultar códigos activos en el diario + los estándar A/B (1,2,3,6,7,8)
                codes = sorted(set([int(dt.code) for dt in by_dt if dt.code and dt.code.isdigit()] + [1, 2, 3, 6, 7, 8]))
                for code in codes:
                    res = client.service.FECompUltimoAutorizado(auth, int(pos_num), code)
                    errs = getattr(res, 'Errors', None)
                    cbte = getattr(res, 'CbteNro', None)
                    if errs:
                        print('    ARCA -> PdV %s CbteTipo %s: ERROR %s' % (pos_num, code, errs))
                    elif cbte or code in [int(dt.code) for dt in by_dt if dt.code and dt.code.isdigit()]:
                        print('    ARCA -> PdV %s CbteTipo %s: UltimoAutorizado = %s' % (pos_num, code, cbte))
                env.cr.commit()  # Persiste token WSAA para no perderlo
            safe(_check_arca)

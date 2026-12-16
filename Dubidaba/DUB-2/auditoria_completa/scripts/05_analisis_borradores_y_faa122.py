# -*- coding: utf-8 -*-
from zeep.helpers import serialize_object

h('05 - ANÁLISIS PROFUNDO: BORRADORES WEB Y FA-A 00002-00000122')

companies = get_company()
Move = env['account.move']
SO = env['sale.order']
PaymentTx = env['payment.transaction']

for comp in companies:
    sub('1) Consulta en ARCA: FA-A 00002-00000122')
    def _check_faa_122():
        conn = comp._l10n_ar_get_connection('wsfe')
        client, auth = conn._get_client()[:2]
        res = client.service.FECompConsultar(auth, {'CbteTipo': 1, 'CbteNro': 122, 'PtoVta': 2})
        print(serialize_object(res))
        env.cr.commit()
    safe(_check_faa_122)

    sub('2) Análisis de los 114 borradores en PdV 2 (¿la venta ya tiene otra factura posted?)')
    drafts = Move.search([
        ('company_id', '=', comp.id),
        ('journal_id', '=', 23),
        ('move_type', 'in', ('out_invoice', 'out_refund')),
        ('state', '=', 'draft'),
    ], order='invoice_date, id')

    print('Total borradores en PdV 2: %d' % len(drafts))

    ya_facturadas = []      # SO ya tiene otra factura posted con CAE
    sin_facturar_real = []  # SO NO tiene ninguna factura posted
    sin_so = []             # Borrador sin SO vinculada

    motivos_count = {}
    meses_sin_facturar = {}

    for m in drafts:
        sos = m.line_ids.mapped('sale_line_ids.order_id')
        if not sos and m.invoice_origin:
            sos = SO.search([('name', 'in', [x.strip() for x in m.invoice_origin.split(',')]), ('company_id', '=', comp.id)])

        # Último mensaje de error/nota en el chatter de la factura
        msgs = env['mail.message'].search([
            ('model', '=', 'account.move'),
            ('res_id', '=', m.id),
            ('message_type', 'in', ('comment', 'notification')),
        ], order='id desc', limit=3)
        last_msg = ' | '.join(strip_html(msg.body)[:120] for msg in msgs if strip_html(msg.body))

        # Chequear documento del partner
        p = m.partner_id
        id_type = p.l10n_latam_identification_type_id
        afip_code = id_type.l10n_ar_afip_code if id_type and has_field('l10n_latam.identification.type', 'l10n_ar_afip_code') else '?'
        vat = (p.vat or '').strip()
        resp = p.l10n_ar_afip_responsibility_type_id.name if has_field('res.partner', 'l10n_ar_afip_responsibility_type_id') and p.l10n_ar_afip_responsibility_type_id else '?'

        # Clasificar problema de documento
        doc_issue = 'OK'
        if m.l10n_latam_document_type_id.code == '1' and afip_code != '80':
            doc_issue = 'FA-A sin CUIT (tipo=%s, vat=%s)' % (afip_code, vat)
        elif afip_code in ('99', False, '?') and vat not in ('', '0'):
            doc_issue = 'DocTipo=%s con vat=%r' % (afip_code, vat)
        elif afip_code == '96' and (not vat.isdigit() or len(vat) < 7 or len(vat) > 8 or vat == '0000000'):
            doc_issue = 'DNI invalido (%r)' % vat
        elif afip_code == '80' and (not vat.isdigit() or len(vat) != 11):
            doc_issue = 'CUIT invalido (%r)' % vat

        if not sos:
            sin_so.append((m, doc_issue, last_msg))
            continue

        other_posted = sos.mapped('invoice_ids').filtered(lambda x: x.id != m.id and x.state == 'posted' and x.move_type == 'out_invoice')
        txs = sos.mapped('transaction_ids').filtered(lambda t: t.state == 'done')
        has_payment = any(bool(t.payment_id) for t in txs)

        info = {
            'm': m, 'sos': sos, 'other_posted': other_posted,
            'txs': txs, 'has_payment': has_payment,
            'doc_issue': doc_issue, 'resp': resp, 'last_msg': last_msg,
        }
        if other_posted:
            ya_facturadas.append(info)
        else:
            sin_facturar_real.append(info)
            motivos_count[doc_issue] = motivos_count.get(doc_issue, 0) + 1
            ym = str(m.invoice_date or m.create_date.date())[:7]
            cnt, tot = meses_sin_facturar.get(ym, (0, 0.0))
            meses_sin_facturar[ym] = (cnt + 1, tot + m.amount_total)

    print('\nRESUMEN BORRADORES:')
    print('  - Ya tienen OTRA factura posted en la misma SO (posible borrador sobrante): %d' % len(ya_facturadas))
    print('  - NO tienen ninguna factura posted (ventas realmente sin facturar en ARCA): %d | Total: $%.2f' % (
        len(sin_facturar_real), sum(x['m'].amount_total for x in sin_facturar_real)))
    print('  - Sin SO vinculada: %d' % len(sin_so))

    sub('2A) Detalle: Ventas que YA tienen otra factura posted (%d)' % len(ya_facturadas))
    for x in ya_facturadas:
        m = x['m']
        op = ', '.join('%s(CAE=%s,$%.2f)' % (o.name, o.l10n_ar_afip_auth_code or '-', o.amount_total) for o in x['other_posted'])
        print('  borrador id=%-6s ($%10.2f, SO=%s) -> YA TIENE: %s | doc=%s' % (
            m.id, m.amount_total, ','.join(x['sos'].mapped('name')), op, x['doc_issue']
        ))

    sub('2B) Resumen por mes y por motivo de las %d ventas SIN factura posted' % len(sin_facturar_real))
    print('Por mes:')
    for ym, (cnt, tot) in sorted(meses_sin_facturar.items()):
        print('  %s: %3d facturas | $%12.2f' % (ym, cnt, tot))
    print('\nPor estado de documento del cliente:')
    for k, v in sorted(motivos_count.items(), key=lambda i: -i[1]):
        print('  %-40s: %d' % (k, v))

    sub('2C) Detalle de las %d ventas SIN factura posted (con pago y chatter)' % len(sin_facturar_real))
    for x in sin_facturar_real:
        m = x['m']
        print('  id=%-6s | doc=%s | %-10s | $%10.2f | SO=%-7s(%s) | pay=%s | %-26s | %s | msg=%s' % (
            m.id, m.l10n_latam_document_type_id.code or '?',
            m.invoice_date or m.create_date.date(), m.amount_total,
            ','.join(x['sos'].mapped('name')), ','.join(x['sos'].mapped('state')),
            'SI' if x['has_payment'] else 'NO',
            (m.partner_id.name or '')[:26],
            x['doc_issue'],
            x['last_msg'][:120]
        ))

    if sin_so:
        sub('2D) Borradores sin SO (%d)' % len(sin_so))
        for m, doc_issue, last_msg in sin_so:
            print('  id=%-6s | %s | $%10.2f | %s | %s' % (m.id, m.invoice_date, m.amount_total, doc_issue, last_msg[:120]))

#!/bin/bash
# Pegar en el shell de Odoo.sh. Agrega scripts/07_motivos_rechazo_borradores.py a ~/tmp/auditoria_completa
mkdir -p ~/tmp/auditoria_completa/scripts && cd ~/tmp/auditoria_completa
cat > ~/tmp/auditoria_completa/scripts/07_motivos_rechazo_borradores.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
h('07 - MOTIVOS DE RECHAZO EN BORRADORES (CHATTER SO, PAYMENT TX Y CONDICIÓN IVA)')

comp = get_company()[0]
Move = env['account.move']
SO = env['sale.order']
Msg = env['mail.message']

drafts = Move.search([
    ('company_id', '=', comp.id),
    ('journal_id', '=', 23),
    ('move_type', 'in', ('out_invoice', 'out_refund')),
    ('state', '=', 'draft'),
], order='invoice_date, id')

print('Total borradores PdV 2: %d' % len(drafts))

sin_resp_iva = 0
post_proc_false = 0
con_msg_so = []

sub('1) Resumen de Condición IVA y payment.transaction en los 114 borradores')
for m in drafts:
    p = m.partner_id
    resp = p.l10n_ar_afip_responsibility_type_id if has_field('res.partner', 'l10n_ar_afip_responsibility_type_id') else False
    if not resp:
        sin_resp_iva += 1

    sos = m.line_ids.mapped('sale_line_ids.order_id')
    if not sos and m.invoice_origin:
        sos = SO.search([('name', 'in', [x.strip() for x in m.invoice_origin.split(',')]), ('company_id', '=', comp.id)])

    txs = sos.mapped('transaction_ids') if sos else env['payment.transaction']
    for tx in txs:
        if has_field('payment.transaction', 'is_post_processed') and not tx.is_post_processed:
            post_proc_false += 1

    # Buscar mensajes en la SO (que no sean solo creación de factura/venta)
    so_msgs = []
    if sos:
        msgs = Msg.search([
            ('model', '=', 'sale.order'),
            ('res_id', 'in', sos.ids),
        ], order='id desc', limit=10)
        for msg in msgs:
            txt = strip_html(msg.body)
            if txt and not any(k in txt for k in ('Sales Order created', 'Quotation confirmed', 'Orden de venta creada', 'Presupuesto confirmado')):
                so_msgs.append('[%s] %s' % (msg.date, txt[:140]))

    tx_info = ', '.join('%s(%s, post=%s, msg=%s)' % (
        t.reference, t.state,
        getattr(t, 'is_post_processed', '?'),
        (strip_html(t.state_message) or '-')[:60]
    ) for t in txs)

    if so_msgs or not resp or (m.invoice_date and str(m.invoice_date) >= '2026-12-01'):
        con_msg_so.append((m, sos, resp, tx_info, so_msgs))

print('  Sin l10n_ar_afip_responsibility_type_id (Condición IVA vacía): %d' % sin_resp_iva)
print('  Con payment.transaction is_post_processed=False: %d' % post_proc_false)

sub('2) Detalle de casos recientes (dic 2026), sin Condición IVA o con notas en SO (%d)' % len(con_msg_so))
for m, sos, resp, tx_info, so_msgs in con_msg_so:
    p = m.partner_id
    id_type = p.l10n_latam_identification_type_id
    afip_code = id_type.l10n_ar_afip_code if id_type and has_field('l10n_latam.identification.type', 'l10n_ar_afip_code') else '?'
    print('  inv=%-6s | doc=%s | %s | $%9.2f | %-24s | tipo=%s vat=%r | respIVA=%s' % (
        m.id, m.l10n_latam_document_type_id.code or '?', m.invoice_date or m.create_date.date(),
        m.amount_total, (p.name or '')[:24], afip_code, p.vat or '',
        resp.name if resp else 'VACIO'
    ))
    print('    tx: %s' % (tx_info or 'sin tx'))
    for sm in so_msgs[:4]:
        print('    SO msg: %s' % sm)
__EOF_AUDIT__
echo 'Listo scripts/07_motivos_rechazo_borradores.py'

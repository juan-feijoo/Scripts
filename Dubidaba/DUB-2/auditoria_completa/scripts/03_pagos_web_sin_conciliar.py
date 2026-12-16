# -*- coding: utf-8 -*-
h('03 - AUDITORÍA DE PAGOS WEB CONFIRMADOS VS FACTURAS "SIN PAGAR" O SIN FACTURA')

companies = get_company()
PaymentTx = env['payment.transaction']
Move = env['account.move']

for comp in companies:
    sub('Compañía: %s (id=%s)' % (comp.name, comp.id))

    # 1) Facturas de venta publicadas en estado not_paid / partial que provienen de órdenes web o tienen payment.transaction done
    tx_done = PaymentTx.search([
        ('company_id', '=', comp.id),
        ('state', '=', 'done'),
    ], order='create_date, id')
    print('Total payment.transaction en estado DONE: %d' % len(tx_done))

    sin_pago_en_factura = []
    sin_factura_o_borrador = []

    for tx in tx_done:
        invs = tx.invoice_ids.filtered(lambda m: m.move_type == 'out_invoice')
        # Si la tx no tiene invoice_ids directo, buscar por sale_order_ids
        if not invs and tx.sale_order_ids:
            invs = tx.sale_order_ids.mapped('invoice_ids').filtered(lambda m: m.move_type == 'out_invoice')

        if not invs:
            if tx.sale_order_ids:
                sin_factura_o_borrador.append((tx, None, 'SIN_FACTURA'))
            continue

        for inv in invs:
            if inv.state == 'draft':
                sin_factura_o_borrador.append((tx, inv, 'FACTURA_BORRADOR'))
            elif inv.state == 'posted' and inv.payment_state in ('not_paid', 'partial'):
                sin_pago_en_factura.append((tx, inv))

    sub('1) Transacciones DONE cuya factura está PUBLICADA pero "Sin pagar" / "Parcial": %d' % len(sin_pago_en_factura))
    by_month = {}
    for tx, inv in sin_pago_en_factura:
        ym = str(inv.invoice_date or tx.create_date.date())[:7]
        by_month.setdefault(ym, []).append((tx, inv))
    print('Resumen por mes: %s' % {k: len(v) for k, v in sorted(by_month.items())})

    for tx, inv in sin_pago_en_factura:
        print('  tx=%-18s ($%10.2f, %s, prov=%s) | inv=%-20s (id=%s, %s, $%10.2f, pay_state=%s) | cliente=%s | SO=%s' % (
            tx.reference, tx.amount, tx.create_date.date(), tx.provider_id.name,
            inv.name, inv.id, inv.invoice_date, inv.amount_total, inv.payment_state,
            (inv.partner_id.name or '')[:28], ','.join(tx.sale_order_ids.mapped('name'))
        ))

    sub('2) Transacciones DONE con SO pero sin factura o factura en borrador: %d' % len(sin_factura_o_borrador))
    for tx, inv, motivo in sin_factura_o_borrador:
        print('  %-17s | tx=%-18s ($%10.2f, %s) | SO=%s (%s) | inv=%s | cliente=%s' % (
            motivo, tx.reference, tx.amount, tx.create_date.date(),
            ','.join(tx.sale_order_ids.mapped('name')),
            ','.join(tx.sale_order_ids.mapped('state')),
            ('%s(id=%s)' % (inv.name, inv.id)) if inv else '-',
            (tx.partner_id.name or '')[:28]
        ))

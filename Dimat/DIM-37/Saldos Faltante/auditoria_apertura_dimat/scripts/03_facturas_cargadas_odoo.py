# -*- coding: utf-8 -*-
# 03 - Relevamiento de TODAS las facturas/NC/ND de proveedores y clientes cargadas en Odoo (incluyendo borrador)
company = get_company()
h('03 - COMPROBANTES DE COMPRAS Y VENTAS CARGADOS EN ODOO (%s)' % company.display_name)

invoices = env['account.move'].with_company(company).search([
    ('company_id', '=', company.id),
    ('move_type', '!=', 'entry'),
], order='move_type, invoice_date, date, id')

counts = {}
for inv in invoices:
    k = (inv.move_type, inv.state)
    counts[k] = counts.get(k, 0) + 1

sub('Resumen por (move_type, state): %s comprobantes totales' % len(invoices))
for k, cnt in sorted(counts.items()):
    print('  %-20s %-12s -> %s' % (k[0], k[1], cnt))

has_doc_type = has_field('account.move', 'l10n_latam_document_type_id')
has_doc_num = has_field('account.move', 'l10n_latam_document_number')
has_pay_state = has_field('account.move', 'payment_state')

# Adjuntos por factura (clave para borradores subidos por PDF/OCR aún sin completar datos)
att_by_move = {}
if invoices:
    atts = env['ir.attachment'].search([
        ('res_model', '=', 'account.move'),
        ('res_id', 'in', invoices.ids),
    ])
    for a in atts:
        att_by_move.setdefault(a.res_id, []).append(a.name)

sub('Detalle completo de comprobantes (TSV)')
print('INV_HDR\tid\tmove_type\tstate\tpayment_state\tname\tdoc_type\tdoc_number\tref\t'
      'journal_name\tpartner_id\tpartner_vat\tpartner_name\tinvoice_date\tdate\tinvoice_date_due\t'
      'currency\tamount_untaxed\tamount_tax\tamount_total\tamount_residual\t'
      'amount_total_signed\tamount_residual_signed\tcreate_date\tcreate_uid\tattachments')

for inv in invoices:
    p = inv.partner_id
    dt_name = inv.l10n_latam_document_type_id.display_name if (has_doc_type and inv.l10n_latam_document_type_id) else ''
    dn_val = inv.l10n_latam_document_number if has_doc_num else ''
    pstate = inv.payment_state if has_pay_state else ''
    att_str = '; '.join(att_by_move.get(inv.id, []))
    print('INV_ROW\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%s\t%s\t%s' % (
        inv.id,
        clean_tsv(inv.move_type),
        clean_tsv(inv.state),
        clean_tsv(pstate),
        clean_tsv(inv.name),
        clean_tsv(dt_name),
        clean_tsv(dn_val),
        clean_tsv(inv.ref),
        clean_tsv(inv.journal_id.name),
        p.id or '',
        clean_tsv(p.vat),
        clean_tsv(p.name),
        clean_tsv(inv.invoice_date),
        clean_tsv(inv.date),
        clean_tsv(inv.invoice_date_due),
        clean_tsv(inv.currency_id.name),
        inv.amount_untaxed,
        inv.amount_tax,
        inv.amount_total,
        inv.amount_residual,
        inv.amount_total_signed,
        inv.amount_residual_signed,
        clean_tsv(inv.create_date),
        clean_tsv(inv.create_uid.name),
        clean_tsv(att_str),
    ))

env.cr.rollback()

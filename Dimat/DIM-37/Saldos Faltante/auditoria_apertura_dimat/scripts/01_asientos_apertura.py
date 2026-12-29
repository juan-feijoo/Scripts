# -*- coding: utf-8 -*-
# 01 - Relevamiento de asientos contables (especialmente APERTURA-CLIENTES y APERTURA-PROVEEDORES)
company = get_company()
h('01 - ASIENTOS CONTABLES Y DE APERTURA (%s)' % company.display_name)

entries = env['account.move'].with_company(company).search([
    ('company_id', '=', company.id),
    ('move_type', '=', 'entry'),
], order='date, id')

sub('Resumen de todos los asientos (move_type=entry): %s registros' % len(entries))
for e in entries:
    print('  id=%s | name=%s | ref=%s | date=%s | state=%s | journal=%s (id=%s) | lines=%s | total=%s' % (
        e.id, e.name, e.ref, e.date, e.state, e.journal_id.name, e.journal_id.id, len(e.line_ids), e.amount_total))

# Detectar campos custom / localización relacionados con reportes TXT
txt_fields = [f for f in env['account.move']._fields if any(k in f.lower() for k in ('txt', 'ignore', 'ignorar', 'citi', 'iva'))]
sub('Campos en account.move relacionados con TXT / IVA: %s' % txt_fields)

opening_moves = entries.filtered(
    lambda m: m.name in OPENING_MOVE_NAMES or 'APERTURA' in (m.ref or '').upper()
)

for m in opening_moves:
    sub('DETALLE ASIENTO %s (id=%s, ref=%s)' % (m.name, m.id, m.ref))
    dump(
        m,
        prefixes=['l10n_', 'x_'],
        names=['id', 'name', 'ref', 'date', 'state', 'journal_id', 'company_id', 'currency_id',
               'amount_total', 'narration', 'create_date', 'create_uid', 'write_date', 'write_uid'] + txt_fields,
    )
    sub('Chatter de %s' % m.name)
    safe(chatter, m)

    sub('Apuntes contables (TSV) de %s: %s líneas' % (m.name, len(m.line_ids)))
    print('OPEN_LINE_HDR\tmove_id\tmove_name\tline_id\taccount_id\taccount_code\taccount_name\taccount_type\t'
          'partner_id\tpartner_vat\tpartner_name\tlabel\tdate_maturity\tdebit\tcredit\tamount_residual\t'
          'reconciled\tfull_reconcile_id\tmatching_number')
    has_match_num = has_field('account.move.line', 'matching_number')
    for l in m.line_ids.sorted('id'):
        acc = l.account_id
        p = l.partner_id
        fr_id = l.full_reconcile_id.id if l.full_reconcile_id else ''
        mnum = l.matching_number if has_match_num else ''
        print('OPEN_LINE\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.2f\t%.2f\t%.2f\t%s\t%s\t%s' % (
            m.id,
            clean_tsv(m.name),
            l.id,
            acc.id,
            clean_tsv(acc.code),
            clean_tsv(acc.name),
            clean_tsv(acc.account_type if has_field('account.account', 'account_type') else ''),
            p.id or '',
            clean_tsv(p.vat),
            clean_tsv(p.name),
            clean_tsv(l.name),
            clean_tsv(l.date_maturity),
            l.debit,
            l.credit,
            l.amount_residual,
            l.reconciled,
            fr_id,
            clean_tsv(mnum),
        ))

env.cr.rollback()

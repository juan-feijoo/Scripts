# -*- coding: utf-8 -*-
import re

h('02 - AUDITORÍA DE FACTURAS SIN CAE, BORRADORES NUMERADOS, DUPLICADOS Y HUECOS')

companies = get_company()
Move = env['account.move']

def parse_num(name):
    if not name:
        return None
    m = re.search(r'(\d+)-(\d+)$', name.strip())
    return (int(m.group(1)), int(m.group(2))) if m else None

for comp in companies:
    sub('Compañía: %s (id=%s)' % (comp.name, comp.id))
    elec_journals = env['account.journal'].with_company(comp).search([
        ('company_id', '=', comp.id),
        ('type', '=', 'sale'),
        ('l10n_latam_use_documents', '=', True),
    ])
    # Filtrar solo diarios con PdV configurado (electrónicos/fiscales)
    pos_journals = elec_journals.filtered(lambda j: j.l10n_ar_afip_pos_number)
    print('Diarios con PdV: %s' % [(j.id, j.name, j.l10n_ar_afip_pos_number, j.l10n_ar_afip_ws) for j in pos_journals])

    # 1. Publicadas sin CAE o con resultado != A
    sub('1) Comprobantes PUBLICADOS sin CAE o con resultado ARCA != A')
    ws_journals = pos_journals.filtered(lambda j: j.l10n_ar_afip_ws)
    no_cae = Move.search([
        ('journal_id', 'in', ws_journals.ids),
        ('move_type', 'in', ('out_invoice', 'out_refund')),
        ('state', '=', 'posted'),
        '|',
        ('l10n_ar_afip_auth_code', '=', False),
        ('l10n_ar_afip_result', '!=', 'A'),
    ], order='journal_id, invoice_date, name, id')
    print('Total encontrados: %d' % len(no_cae))
    for m in no_cae:
        print('  id=%-6s | %-20s | %-10s | %s | %-30s | $%10.2f | CAE=%s | res=%s | origen=%s' % (
            m.id, m.name, m.invoice_date, m.l10n_latam_document_type_id.code or '?',
            (m.partner_id.name or '')[:30], m.amount_total,
            m.l10n_ar_afip_auth_code or 'VACIO', m.l10n_ar_afip_result or 'VACIO',
            m.invoice_origin or '-'
        ))

    # 2. Borradores o cancelados con número asignado o con CAE
    sub('2) Borradores / Cancelados con número asignado (!= "/") o con CAE')
    weird_drafts = Move.search([
        ('journal_id', 'in', pos_journals.ids),
        ('move_type', 'in', ('out_invoice', 'out_refund')),
        ('state', 'in', ('draft', 'cancel')),
        '|', '|',
        ('name', 'not in', (False, '/')),
        ('l10n_ar_afip_auth_code', '!=', False),
        ('invoice_origin', '!=', False),
    ], order='journal_id, state, invoice_date, id')
    # Separar: borradores con número/CAE vs borradores sin número de origen web
    with_num_or_cae = weird_drafts.filtered(lambda m: (m.name and m.name != '/') or m.l10n_ar_afip_auth_code)
    print('Borradores/Cancelados con número o CAE: %d' % len(with_num_or_cae))
    for m in with_num_or_cae:
        print('  id=%-6s | state=%-6s | %-20s | %-10s | %-30s | $%10.2f | CAE=%s | origen=%s' % (
            m.id, m.state, m.name, m.invoice_date, (m.partner_id.name or '')[:30],
            m.amount_total, m.l10n_ar_afip_auth_code or '-', m.invoice_origin or '-'
        ))

    drafts_no_num = weird_drafts.filtered(lambda m: m.state == 'draft' and (not m.name or m.name == '/') and not m.l10n_ar_afip_auth_code)
    print('Borradores sin número ("/") y sin CAE con origen: %d' % len(drafts_no_num))
    for m in drafts_no_num:
        print('  id=%-6s | %-10s | %-30s | $%10.2f | origen=%s | doc=%s(%s)' % (
            m.id, m.invoice_date or m.create_date.date(), (m.partner_id.name or '')[:30],
            m.amount_total, m.invoice_origin or '-',
            m.partner_id.l10n_latam_identification_type_id.l10n_ar_afip_code or '?',
            m.partner_id.vat or 'VACIO'
        ))

    # 3. Duplicados y huecos de secuencia en posted
    sub('3) Duplicados y huecos de secuencia en comprobantes PUBLICADOS')
    all_posted = Move.search([
        ('journal_id', 'in', pos_journals.ids),
        ('move_type', 'in', ('out_invoice', 'out_refund')),
        ('state', '=', 'posted'),
    ], order='id')

    groups = {}
    for m in all_posted:
        parsed = parse_num(m.name)
        if not parsed:
            continue
        key = (m.journal_id.id, m.journal_id.name, m.l10n_latam_document_type_id.code or '?', m.l10n_latam_document_type_id.name or '?', parsed[0])
        groups.setdefault(key, []).append((parsed[1], m))

    for (jid, jname, dcode, dname, pdv), items in sorted(groups.items()):
        nums = [n for n, _ in items]
        seen = {}
        dups = []
        for n, m in items:
            if n in seen:
                dups.append((n, seen[n].id, m.id))
            else:
                seen[n] = m
        min_n, max_n = min(nums), max(nums)
        missing = sorted(set(range(min_n, max_n + 1)) - set(nums))
        print('  Diario [%s] %s | Doc %s (%s) | PdV %05d | cant=%d | rango=%d..%d | duplicados=%d | huecos=%d' % (
            jid, jname, dcode, dname, pdv, len(items), min_n, max_n, len(dups), len(missing)
        ))
        if dups:
            print('    DUPLICADOS: %s' % dups)
        if missing:
            print('    HUECOS (primeros 50): %s' % missing[:50])

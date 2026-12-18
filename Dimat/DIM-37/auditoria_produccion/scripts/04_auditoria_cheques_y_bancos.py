# -*- coding: utf-8 -*-
# 04 - Auditoría de diarios de tesorería, métodos de cheque, bancos y clientes de cheques
import re

company = get_company()
h('04 - AUDITORÍA CHEQUES, DIARIOS, BANCOS Y MÉTODOS (%s)' % company.name)

TERCEROS_CUSTOMERS = ['ASOC. MUTUAL FARBIO DE FARMACEUTICOS Y BIOQUIM.', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 'BIOCIEN SRL', 'CLINICA BOEDO SOCIEDAD DE RESPONSABILIDAD LIMITADA', 'CLINICA DEL NIÑO DE QUILMES S.A.', 'CLINICA PRIVADA SAN MARCOS S.A.', 'DE LA TORRE MARIA KARINA', 'DOCTUS DIAGNOSTICO S.R.L.', 'DROGUERIA LUMA S.A.', 'GERENCIAMIENTO HOSPITALARIO S.A.', 'GRUPO DIAGNOSTICO S.R.L.', 'INST. MEDICO ARG. DE REHABILITACION S R L', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 'MEDISTORE S.R.L.', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 'ORGANIZACION MEDICA S.A.', 'PRESTACIONES DE EXCELENCIA S.A.', 'SILVER CROSS AMERICA INC. S.A.']

XLS_BANKS = [('011', 'Banco de la Nación Argentina'), ('014', 'Banco de la Provincia de Buenos Aires'), ('017', 'Banco Francés del  Río de la Plata'), ('027', 'Banco Superville Societe Generale SA'), ('072', 'santander'), ('191', 'Banco Credicoop Coop. Ltdo.'), ('285', 'Banco Macro de Misiones SA')]

sub('Diarios bank/cash y métodos de pago (inbound / outbound)')
journals = env['account.journal'].with_company(company).search([
    ('company_id', '=', company.id),
    ('type', 'in', ['bank', 'cash']),
], order='type, id')
for j in journals:
    in_m = [(l.id, l.name, l.payment_method_id.code, l.payment_account_id.code if l.payment_account_id else None)
            for l in j.inbound_payment_method_line_ids]
    out_m = [(l.id, l.name, l.payment_method_id.code, l.payment_account_id.code if l.payment_account_id else None)
             for l in j.outbound_payment_method_line_ids]
    print('  [id=%-3s] %-8s %-40s type=%-4s bank=%s' % (
        j.id, j.code, (j.name or '')[:40], j.type, j.bank_id.name if j.bank_id else None))
    print('      inbound : %s' % in_m)
    print('      outbound: %s' % out_m)
    if has_field('account.journal', 'l10n_latam_checkbook_ids'):
        cbs = [(cb.id, cb.name, cb.type if has_field('l10n_latam.checkbook', 'type') else None)
               for cb in j.l10n_latam_checkbook_ids]
        if cbs:
            print('      checkbooks: %s' % cbs)

sub('Modelos y campos de cheques disponibles en Odoo')
for mname in ['account.payment', 'l10n_latam.check', 'l10n_latam.checkbook']:
    if mname in env:
        M = env[mname]
        fnames = sorted(f for f in M._fields if 'check' in f or 'l10n_latam' in f or f in (
            'partner_id', 'amount', 'date', 'journal_id', 'payment_method_line_id', 'payment_type', 'partner_type', 'memo', 'ref'))
        print('  Modelo %s:' % mname)
        for fn in fnames:
            fld = M._fields[fn]
            print('    %-38s %-12s req=%-5s rel=%s' % (fn, fld.type, fld.required, getattr(fld, 'comodel_name', '')))

sub('Bancos en Odoo (res.bank) vs códigos de bancos en Excel')
ar = env['res.country'].search([('code', '=', 'AR')], limit=1)
all_banks = env['res.bank'].search([])
print('  Total res.bank en Odoo: %s' % len(all_banks))
for b in all_banks[:40]:
    bic = b.bic if has_field('res.bank', 'bic') else None
    l10n_code = b.l10n_ar_code if has_field('res.bank', 'l10n_ar_code') else None
    print('    [id=%-4s] name=%-40s bic=%-10s l10n_ar_code=%s' % (b.id, (b.name or '')[:40], bic, l10n_code))
print('  Bancos requeridos por Excel terceros:')
for cb, nb in XLS_BANKS:
    print('    cod=%s | %s' % (cb, nb))

sub('Cruce de 18 clientes de Cheques de Terceros contra res.partner')
def norm(s):
    s = (s or '').upper().strip()
    s = re.sub(r'[.,]+', ' ', s)
    return re.sub(r'\s+', ' ', s)

Partner = env['res.partner'].with_company(company).with_context(active_test=False)
all_p = Partner.search(['|', ('company_id', '=', False), ('company_id', '=', company.id)])
by_name = {}
for p in all_p:
    by_name.setdefault(norm(p.name), []).append(p)

for cname in TERCEROS_CUSTOMERS:
    ms = by_name.get(norm(cname), [])
    if len(ms) == 1:
        p = ms[0]
        print('  OK  %-52s -> id=%-5s ref=%r vat=%r' % (cname[:52], p.id, p.ref, p.vat))
    elif len(ms) > 1:
        print('  DUP %-52s -> %s' % (cname[:52], [(m.id, m.ref, m.name) for m in ms]))
    else:
        pref = norm(cname)[:12]
        cand = [p for p in all_p if norm(p.name).startswith(pref)] if len(pref) >= 8 else []
        print('  MISS %-51s -> candidatos=%s' % (cname[:51], [(c.id, c.ref, c.name) for c in cand[:5]]))

sub('Prueba en memoria: crear account.payment en borrador (cheque tercero y cheque propio)')
Pay = env['account.payment'].with_company(company)
test_cust = all_p.filtered(lambda p: p.vat)[:1]
# Buscar método new_third_party_checks
in_line = env['account.payment.method.line'].search([
    ('journal_id.company_id', '=', company.id),
    ('payment_type', '=', 'inbound'),
    ('code', 'ilike', 'check'),
], limit=5)
print('  Métodos inbound con "check": %s' % [(l.id, l.journal_id.code, l.name, l.code) for l in in_line])
out_line = env['account.payment.method.line'].search([
    ('journal_id.company_id', '=', company.id),
    ('payment_type', '=', 'outbound'),
    ('code', 'ilike', 'check'),
], limit=5)
print('  Métodos outbound con "check": %s' % [(l.id, l.journal_id.code, l.name, l.code) for l in out_line])

if in_line and test_cust:
    l = in_line[0]
    pvals = {
        'payment_type': 'inbound',
        'partner_type': 'customer',
        'partner_id': test_cust.id,
        'journal_id': l.journal_id.id,
        'payment_method_line_id': l.id,
        'amount': 1000.0,
        'date': '2026-12-15',
    }
    if has_field('account.payment', 'l10n_latam_check_number'):
        pvals['l10n_latam_check_number'] = '99999999'
    if has_field('account.payment', 'l10n_latam_check_payment_date'):
        pvals['l10n_latam_check_payment_date'] = '2027-01-15'
    if has_field('account.payment', 'l10n_latam_check_bank_id') and all_banks:
        pvals['l10n_latam_check_bank_id'] = all_banks[0].id
    if has_field('account.payment', 'l10n_latam_check_issuer_vat'):
        pvals['l10n_latam_check_issuer_vat'] = test_cust.vat
    try:
        tp = Pay.create(pvals)
        print('  OK borrador cheque tercero -> id=%s state=%s name=%s' % (tp.id, tp.state, tp.name))
    except Exception as e:
        print('  ERROR borrador cheque tercero: %s' % e)
    finally:
        env.cr.rollback()

if out_line:
    l = out_line[0]
    pvals = {
        'payment_type': 'outbound',
        'partner_type': 'supplier',
        'journal_id': l.journal_id.id,
        'payment_method_line_id': l.id,
        'amount': 1000.0,
        'date': '2026-12-15',
    }
    if has_field('account.payment', 'l10n_latam_check_number'):
        pvals['l10n_latam_check_number'] = '88888888'
    if has_field('account.payment', 'l10n_latam_check_payment_date'):
        pvals['l10n_latam_check_payment_date'] = '2027-01-15'
    try:
        tp = Pay.create(pvals)
        print('  OK borrador cheque propio SIN partner -> id=%s state=%s' % (tp.id, tp.state))
    except Exception as e:
        print('  Borrador cheque propio SIN partner falló (%s); probando CON partner...' % e)
        env.cr.rollback()
        if test_cust:
            pvals['partner_id'] = test_cust.id
            try:
                tp = Pay.create(pvals)
                print('  OK borrador cheque propio CON partner -> id=%s state=%s' % (tp.id, tp.state))
            except Exception as e2:
                print('  ERROR borrador cheque propio CON partner: %s' % e2)
            finally:
                env.cr.rollback()

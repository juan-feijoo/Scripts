# -*- coding: utf-8 -*-
# 02 - Verificación post-importación de cheques en borrador (solo lectura)
import os

company = get_company()
h('02 - VERIFICACIÓN DE CHEQUES EN ODOO (%s)' % company.name)

data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_cheques_data.py'),
    os.path.expanduser('~/tmp/importacion_cheques/scripts/_cheques_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

Pay = env['account.payment'].with_company(company)
for label, domain, exp_cnt, exp_sum in [
    ('Cheques de Terceros (CSH2 inbound)',
     [('company_id', '=', company.id), ('journal_id.code', '=', 'CSH2'), ('payment_type', '=', 'inbound'), ('state', '!=', 'cancel')],
     len(TERCEROS_CHEQUES), round(sum(x[5] for x in TERCEROS_CHEQUES), 2)),
    ('Cheques Propios (BNK3 outbound)',
     [('company_id', '=', company.id), ('journal_id.code', '=', 'BNK3'), ('payment_type', '=', 'outbound'), ('state', '!=', 'cancel')],
     len(PROPIOS_CHEQUES), round(sum(x[5] for x in PROPIOS_CHEQUES), 2)),
]:
    sub(label)
    pays = Pay.search(domain)
    tot = round(sum(pays.mapped('amount')), 2)
    states = {}
    for p in pays:
        states[p.state] = states.get(p.state, 0) + 1
    print('  Encontrados: %s (esperado %s) | Estados: %s' % (len(pays), exp_cnt, states))
    print('  Suma total : %.2f (esperado %.2f) | Diff: %.2f' % (tot, exp_sum, tot - exp_sum))
    if pays:
        chks = pays.mapped('l10n_latam_new_check_ids')
        print('  Cheques l10n_latam.check vinculados: %s' % len(chks))

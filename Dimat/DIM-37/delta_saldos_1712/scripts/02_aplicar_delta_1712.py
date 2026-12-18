# -*- coding: utf-8 -*-
# 02 - Aplicar asiento delta 15/12 -> 17/12 en Producción (contra cuenta puente 6.0.0.00.030)
# Por defecto DRY_RUN=True (rollback). Para aplicar: DRY_RUN=0
# Opcional: MODE=ONLY_ALTAS para cargar solo nuevas facturas/NC sin las bajas del 16-17/12.
import os
import re
from collections import defaultdict

company = get_company()
DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')
DELTA_DATE = os.environ.get('DELTA_DATE', '2026-12-17').strip()
JOURNAL_CODE = os.environ.get('JOURNAL_CODE', 'MISC').strip()
BRIDGE_ACC_CODE = os.environ.get('BRIDGE_ACC_CODE', '6.0.0.00.030').strip()
MODE = os.environ.get('MODE', 'ALL').strip().upper()  # ALL | ONLY_ALTAS

REF_DELTA_CLI = 'APERTURA-DELTA-CLIENTES-1712'
REF_DELTA_PRO = 'APERTURA-DELTA-PROVEEDORES-1712'

h('02 - APLICAR DELTA SALDOS 17/12 (%s | DRY_RUN=%s | DATE=%s | MODE=%s)' % (
    company.name, DRY_RUN, DELTA_DATE, MODE))

data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_delta_data.py'),
    os.path.expanduser('~/tmp/delta_saldos_1712/scripts/_delta_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
if not data_file:
    raise RuntimeError('No se encontró scripts/_delta_data.py')
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

Journal = env['account.journal'].with_company(company)
journal = Journal.search([('company_id', '=', company.id), ('code', '=', JOURNAL_CODE), ('type', '=', 'general')], limit=1)
if not journal:
    raise RuntimeError('No se encontró diario %s' % JOURNAL_CODE)

Account = env['account.account'].with_company(company)
co_dom = [('company_ids', 'in', [company.id])] if has_field('account.account', 'company_ids') else []
bridge_acc = Account.search([('code', '=', BRIDGE_ACC_CODE)] + co_dom, limit=1)
if not bridge_acc:
    raise RuntimeError('No se encontró cuenta puente %s' % BRIDGE_ACC_CODE)

default_rec = Account.search([('code', '=', '1.1.3.01.010'), ('account_type', '=', 'asset_receivable')] + co_dom, limit=1)
default_pay = Account.search([('code', '=', '2.1.1.01.010'), ('account_type', '=', 'liability_payable')] + co_dom, limit=1)

def norm(s):
    s = (s or '').upper().strip()
    s = re.sub(r'[.,]+', ' ', s)
    return re.sub(r'\s+', ' ', s)

Partner = env['res.partner'].with_company(company).with_context(active_test=False)
all_p = Partner.search(['|', ('company_id', '=', False), ('company_id', '=', company.id)])
by_ref = {}
by_name = {}
for p in all_p:
    if p.ref:
        by_ref.setdefault(p.ref.strip().upper(), []).append(p)
    nn = norm(p.name)
    if nn:
        by_name.setdefault(nn, []).append(p)

ar_country = env['res.country'].search([('code', '=', 'AR')], limit=1)
ri_type = (env['l10n_ar.afip.responsibility.type'].search([('code', '=', '1')], limit=1)
           if 'l10n_ar.afip.responsibility.type' in env else False)
created_partners = []

def resolve_partner(cod, name, role):
    kref = cod.strip().upper()
    ms = by_ref.get(kref, [])
    if not ms:
        ms = by_name.get(norm(name), [])
    if len(ms) > 1:
        raise RuntimeError('Coincidencia múltiple para %s (%s): %s' % (cod, name, [(m.id, m.ref, m.name) for m in ms]))
    if len(ms) == 1:
        return ms[0]
    clean_name = re.sub(r'\s+', ' ', name).strip()
    vals = {
        'name': clean_name,
        'ref': cod.strip(),
        'company_type': 'company',
        'country_id': ar_country.id if ar_country else False,
    }
    if ri_type and has_field('res.partner', 'l10n_ar_afip_responsibility_type_id'):
        vals['l10n_ar_afip_responsibility_type_id'] = ri_type.id
    if role == 'customer' and has_field('res.partner', 'customer_rank'):
        vals['customer_rank'] = 1
    if role == 'supplier' and has_field('res.partner', 'supplier_rank'):
        vals['supplier_rank'] = 1
    p = env['res.partner'].with_company(company).create(vals)
    by_ref.setdefault(kref, []).append(p)
    by_name.setdefault(norm(clean_name), []).append(p)
    created_partners.append((role, cod, clean_name, p.id))
    return p

def create_delta_move(move_ref, orig_ref, role, partner_list, line_list):
    if MODE == 'ONLY_ALTAS':
        line_list = [x for x in line_list if x[5] in ('ALTA', 'AJUSTE')]
    sub('Procesando %s (%s líneas, MODE=%s)' % (move_ref, len(line_list), MODE))
    Move = env['account.move'].with_company(company)
    existing = Move.search([('company_id', '=', company.id), ('ref', '=', move_ref), ('state', '!=', 'cancel')], limit=1)
    if existing:
        print('  !! YA EXISTE asiento %s [id=%s, state=%s]. Omitido.' % (existing.name, existing.id, existing.state))
        return existing

    pmap = {}
    amap = {}
    for cod, nom, _so, _sn, _dl in partner_list:
        p = resolve_partner(cod, nom, role)
        pmap[cod] = p
        if role == 'customer':
            acc = p.property_account_receivable_id
            if not acc or acc.account_type != 'asset_receivable' or not acc.reconcile:
                acc = default_rec
        else:
            acc = p.property_account_payable_id
            if not acc or acc.account_type != 'liability_payable' or not acc.reconcile:
                acc = default_pay
        amap[cod] = acc

    cmds = []
    tot_d = 0.0
    tot_c = 0.0
    delta_by_pid = defaultdict(float)
    skipped_already_in_odoo = []

    # Buscar facturas reales ya cargadas en Odoo para esos partners (ej. compras 16-17/12 cargadas manual)
    existing_partner_moves = Move.search([
        ('company_id', '=', company.id),
        ('partner_id', 'in', [p.id for p in pmap.values()]),
        ('move_type', 'in', ['in_invoice', 'in_refund', 'out_invoice', 'out_refund']),
        ('state', '!=', 'cancel'),
    ])
    moves_by_pid = defaultdict(list)
    for em in existing_partner_moves:
        moves_by_pid[em.partner_id.id].append(em)

    for cod, _nom, label, d_vto, imp, tmov in line_list:
        p = pmap[cod]
        acc = amap[cod]
        if tmov == 'ALTA':
            # Extraer PPPPP-NNNNNNNN desde ncomp (ej. A0000300083681 -> 00003-00083681)
            m_num = re.search(r'[A-Z0-9](\d{5})(\d{8})', label)
            if m_num:
                fmt_num = '%s-%s' % (m_num.group(1), m_num.group(2))
                dup_m = next((em for em in moves_by_pid.get(p.id, []) if fmt_num in (em.name or '')), None)
                if dup_m:
                    skipped_already_in_odoo.append((cod, p.name, label, imp, dup_m.id, dup_m.name))
                    continue

        if imp > 0:
            deb, cre = round(imp, 2), 0.0
        else:
            deb, cre = 0.0, round(abs(imp), 2)
        tot_d = round(tot_d + deb, 2)
        tot_c = round(tot_c + cre, 2)
        delta_by_pid[p.id] = round(delta_by_pid[p.id] + (deb - cre), 2)
        cmds.append((0, 0, {
            'partner_id': p.id,
            'account_id': acc.id,
            'name': label,
            'date_maturity': d_vto or DELTA_DATE,
            'debit': deb,
            'credit': cre,
        }))

    if skipped_already_in_odoo:
        print('  Omitidas por ya existir como comprobante en Odoo (%s):' % len(skipped_already_in_odoo))
        for sk in skipped_already_in_odoo:
            print('    %s (%s) | %s | imp=%.2f -> ya existe [id=%s] %s' % sk)

    net = round(tot_d - tot_c, 2)
    b_deb, b_cre = (0.0, net) if net > 0 else (abs(net), 0.0)
    cmds.append((0, 0, {
        'partner_id': False,
        'account_id': bridge_acc.id,
        'name': 'Contrapartida %s' % move_ref,
        'debit': b_deb,
        'credit': b_cre,
    }))

    move = Move.create({
        'move_type': 'entry',
        'journal_id': journal.id,
        'company_id': company.id,
        'date': DELTA_DATE,
        'ref': move_ref,
        'line_ids': cmds,
    })
    move.action_post()
    print('  Asiento delta creado y publicado: %s (id=%s) | líneas=%s | Déb=%.2f | Cré=%.2f | Neto partners=%.2f' % (
        move.name, move.id, len(move.line_ids),
        sum(move.line_ids.mapped('debit')), sum(move.line_ids.mapped('credit')), net))

    # Validar delta por partner dentro del asiento recién creado
    act_delta = defaultdict(float)
    for ml in move.line_ids.filtered(lambda l: l.partner_id):
        act_delta[ml.partner_id.id] = round(act_delta[ml.partner_id.id] + ml.balance, 2)
    bad = [(pid, exp_v, act_delta.get(pid, 0.0)) for pid, exp_v in delta_by_pid.items()
           if abs(act_delta.get(pid, 0.0) - exp_v) >= 0.01]
    if bad:
        raise RuntimeError('Diferencias en delta por partner: %s' % bad[:10])
    print('  OK validación delta por partner: %s/%s coinciden al centavo!' % (
        len(delta_by_pid), len(delta_by_pid)))
    return move

create_delta_move(REF_DELTA_CLI, 'APERTURA-CLIENTES-DIM37', 'customer', CUSTOMER_DELTA_PARTNERS, CUSTOMER_DELTA_LINES)
create_delta_move(REF_DELTA_PRO, 'APERTURA-PROVEEDORES-DIM37', 'supplier', SUPPLIER_DELTA_PARTNERS, SUPPLIER_DELTA_LINES)

if created_partners:
    sub('Partners creados (%s)' % len(created_partners))
    for cp in created_partners:
        print('  %s | cod=%s | name=%r | id=%s' % cp)

sub('Control de persistencia (DRY_RUN=%s)' % DRY_RUN)
if DRY_RUN:
    env.cr.rollback()
    print('  [DRY_RUN=True] Se ejecutó env.cr.rollback(). Ningún dato fue guardado.')
    print('  Para aplicar definitivamente: DRY_RUN=0')
else:
    env.cr.commit()
    print('  [DRY_RUN=False] Se ejecutó env.cr.commit(). Delta guardado en la base.')

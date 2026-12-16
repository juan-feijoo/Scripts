# -*- coding: utf-8 -*-
# 01 - Importación de saldos de clientes y proveedores mediante asiento de apertura
# Por defecto corre en DRY_RUN=True (hace rollback al final).
# Para confirmar cambios en DB: DRY_RUN=0 odoo-bin shell ...
import os
import re
from collections import defaultdict

company = get_company()
DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')
OPENING_DATE = os.environ.get('OPENING_DATE', '2026-12-15').strip()
JOURNAL_CODE = os.environ.get('JOURNAL_CODE', 'MISC').strip()
BRIDGE_ACC_CODE = os.environ.get('BRIDGE_ACC_CODE', '6.0.0.00.030').strip()
BRIDGE_ACC_NAME = os.environ.get('BRIDGE_ACC_NAME', 'Puente Apertura Saldos Clientes/Proveedores').strip()

REF_CLIENTES = 'APERTURA-CLIENTES-DIM37'
REF_PROVEEDORES = 'APERTURA-PROVEEDORES-DIM37'
PERSON_CODES = {'ALFR00'}

h('01 - IMPORTACIÓN DE SALDOS (%s | DRY_RUN=%s | DATE=%s)' % (company.name, DRY_RUN, OPENING_DATE))

# Cargar dataset limpio desde _saldos_data.py
data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_saldos_data.py'),
    os.path.expanduser('~/tmp/importacion_saldos/scripts/_saldos_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
if not data_file:
    raise RuntimeError('No se encontró scripts/_saldos_data.py en: %s' % data_paths)
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

print('Dataset cargado: %s proveedores (%s líneas), %s clientes (%s líneas)' % (
    len(SUPPLIER_PARTNERS), len(SUPPLIER_LINES), len(CUSTOMER_PARTNERS), len(CUSTOMER_LINES)))

# 1. Diario MISC
Journal = env['account.journal'].with_company(company)
journal = Journal.search([
    ('company_id', '=', company.id),
    ('code', '=', JOURNAL_CODE),
    ('type', '=', 'general'),
], limit=1)
if not journal:
    journal = Journal.search([('company_id', '=', company.id), ('type', '=', 'general')], limit=1)
if not journal:
    raise RuntimeError('No se encontró diario tipo general (code=%s) en %s' % (JOURNAL_CODE, company.name))
print('Diario destino: [id=%s] %s - %s' % (journal.id, journal.code, journal.name))

# 2. Cuenta puente de apertura (buscar o crear)
Account = env['account.account'].with_company(company)
acc_domain = [('code', '=', BRIDGE_ACC_CODE)]
if has_field('account.account', 'company_ids'):
    acc_domain.append(('company_ids', 'in', [company.id]))
elif has_field('account.account', 'company_id'):
    acc_domain.append(('company_id', '=', company.id))
bridge_acc = Account.search(acc_domain, limit=1)
if not bridge_acc:
    acc_vals = {
        'code': BRIDGE_ACC_CODE,
        'name': BRIDGE_ACC_NAME,
        'account_type': 'asset_current',
        'reconcile': False,
    }
    if has_field('account.account', 'company_ids'):
        acc_vals['company_ids'] = [(4, company.id)]
    elif has_field('account.account', 'company_id'):
        acc_vals['company_id'] = company.id
    bridge_acc = Account.create(acc_vals)
    print('Cuenta puente CREADA: [id=%s] %s - %s' % (bridge_acc.id, bridge_acc.code, bridge_acc.name))
else:
    print('Cuenta puente existente: [id=%s] %s - %s' % (bridge_acc.id, bridge_acc.code, bridge_acc.name))

# 3. Cuentas default por cobrar/pagar de fallback (si algún partner no tuviera)
default_rec = Account.search([
    ('code', '=', '1.1.3.01.010'),
    ('account_type', '=', 'asset_receivable'),
] + ([('company_ids', 'in', [company.id])] if has_field('account.account', 'company_ids') else []), limit=1)
default_pay = Account.search([
    ('code', '=', '2.1.1.01.010'),
    ('account_type', '=', 'liability_payable'),
] + ([('company_ids', 'in', [company.id])] if has_field('account.account', 'company_ids') else []), limit=1)


def norm(s):
    s = (s or '').upper().strip()
    s = re.sub(r'[.,]+', ' ', s)
    s = re.sub(r'\s+', ' ', s)
    return s


Partner = env['res.partner'].with_company(company).with_context(active_test=False)
all_partners = Partner.search(['|', ('company_id', '=', False), ('company_id', '=', company.id)])
by_ref = {}
by_name_norm = {}
for p in all_partners:
    if p.ref:
        by_ref.setdefault(p.ref.strip().upper(), []).append(p)
    nn = norm(p.name)
    if nn:
        by_name_norm.setdefault(nn, []).append(p)

ar_country = env['res.country'].search([('code', '=', 'AR')], limit=1)
ri_type = (env['l10n_ar.afip.responsibility.type'].search([('code', '=', '1')], limit=1)
           if 'l10n_ar.afip.responsibility.type' in env else False)

created_partners = []
matched_by_name = []
archived_warn = []


def resolve_partner(cod, name, role):
    key_ref = cod.strip().upper()
    matches = by_ref.get(key_ref, [])
    via = 'ref'
    if not matches:
        matches = by_name_norm.get(norm(name), [])
        via = 'name'
    if len(matches) > 1:
        raise RuntimeError('Coincidencia múltiple para %s (%s) vía %s: %s' % (
            cod, name, via, [(m.id, m.ref, m.name) for m in matches]))
    if len(matches) == 1:
        p = matches[0]
        if via == 'name':
            matched_by_name.append((role, cod, name, p.id, p.ref, p.name))
        if not p.active:
            archived_warn.append((role, cod, p.id, p.name))
        return p

    # Crear faltante
    clean_name = re.sub(r'\s+', ' ', name).strip()
    vals = {
        'name': clean_name,
        'ref': cod.strip(),
        'company_type': 'person' if key_ref in PERSON_CODES else 'company',
        'country_id': ar_country.id if ar_country else False,
    }
    if ri_type and has_field('res.partner', 'l10n_ar_afip_responsibility_type_id'):
        vals['l10n_ar_afip_responsibility_type_id'] = ri_type.id
    if role == 'customer' and has_field('res.partner', 'customer_rank'):
        vals['customer_rank'] = 1
    if role == 'supplier' and has_field('res.partner', 'supplier_rank'):
        vals['supplier_rank'] = 1
    p = env['res.partner'].with_company(company).create(vals)
    by_ref.setdefault(key_ref, []).append(p)
    by_name_norm.setdefault(norm(clean_name), []).append(p)
    created_partners.append((role, cod, clean_name, p.id))
    return p


def build_and_post_move(move_ref, role, partner_list, line_list):
    sub('Procesando %s (%s partners, %s líneas)' % (move_ref, len(partner_list), len(line_list)))
    Move = env['account.move'].with_company(company)
    existing = Move.search([
        ('company_id', '=', company.id),
        ('ref', '=', move_ref),
        ('state', '!=', 'cancel'),
    ], limit=1)
    if existing:
        print('  !! YA EXISTE asiento %s [id=%s, state=%s]. Se omite para evitar duplicación.' % (
            existing.name, existing.id, existing.state))
        return existing

    # Resolver todos los partners primero
    partner_map = {}
    acc_map = {}
    for cod, nom, _net in partner_list:
        p = resolve_partner(cod, nom, role)
        partner_map[cod] = p
        if role == 'customer':
            acc = p.property_account_receivable_id
            if not acc or acc.account_type != 'asset_receivable' or not acc.reconcile:
                print('  !! Partner %s (id=%s) sin receivable válida (%s), uso fallback %s' % (
                    cod, p.id, acc.code if acc else None, default_rec.code))
                acc = default_rec
        else:
            acc = p.property_account_payable_id
            if not acc or acc.account_type != 'liability_payable' or not acc.reconcile:
                print('  !! Partner %s (id=%s) sin payable válida (%s), uso fallback %s' % (
                    cod, p.id, acc.code if acc else None, default_pay.code))
                acc = default_pay
        acc_map[cod] = acc

    line_cmds = []
    tot_debit = 0.0
    tot_credit = 0.0
    expected_by_pid = defaultdict(float)

    for cod, _nom, label, d_vto, imp in line_list:
        p = partner_map[cod]
        acc = acc_map[cod]
        # En Ventas (customer): imp > 0 -> debit; imp < 0 -> credit.
        # En Compras (supplier): imp < 0 (deuda nuestra) -> credit; imp > 0 (a favor nuestro) -> debit.
        if imp > 0:
            debit = round(imp, 2)
            credit = 0.0
        else:
            debit = 0.0
            credit = round(abs(imp), 2)
        tot_debit = round(tot_debit + debit, 2)
        tot_credit = round(tot_credit + credit, 2)
        expected_by_pid[p.id] = round(expected_by_pid[p.id] + (debit - credit), 2)

        line_cmds.append((0, 0, {
            'partner_id': p.id,
            'account_id': acc.id,
            'name': label,
            'date_maturity': d_vto or OPENING_DATE,
            'debit': debit,
            'credit': credit,
        }))

    # Contrapartida global en cuenta puente
    net_diff = round(tot_debit - tot_credit, 2)
    if net_diff > 0:
        b_debit, b_credit = 0.0, net_diff
    else:
        b_debit, b_credit = abs(net_diff), 0.0
    line_cmds.append((0, 0, {
        'partner_id': False,
        'account_id': bridge_acc.id,
        'name': 'Contrapartida %s' % move_ref,
        'debit': b_debit,
        'credit': b_credit,
    }))

    move = Move.create({
        'move_type': 'entry',
        'journal_id': journal.id,
        'company_id': company.id,
        'date': OPENING_DATE,
        'ref': move_ref,
        'line_ids': line_cmds,
    })
    move.action_post()

    # Verificación contable en transacción
    m_deb = round(sum(move.line_ids.mapped('debit')), 2)
    m_cre = round(sum(move.line_ids.mapped('credit')), 2)
    print('  Asiento creado y publicado: %s (id=%s) | state=%s | líneas=%s | Débito=%.2f | Crédito=%.2f' % (
        move.name, move.id, move.state, len(move.line_ids), m_deb, m_cre))
    if abs(m_deb - m_cre) >= 0.01:
        raise RuntimeError('Asiento desbalanceado: %s vs %s' % (m_deb, m_cre))

    # Verificar saldo por partner dentro de este asiento
    actual_by_pid = defaultdict(float)
    for ml in move.line_ids.filtered(lambda l: l.partner_id):
        actual_by_pid[ml.partner_id.id] = round(actual_by_pid[ml.partner_id.id] + ml.balance, 2)
    mismatches = []
    for pid, exp_bal in expected_by_pid.items():
        act_bal = actual_by_pid.get(pid, 0.0)
        if abs(exp_bal - act_bal) >= 0.01:
            mismatches.append((pid, exp_bal, act_bal))
    if mismatches:
        raise RuntimeError('Diferencias por partner en %s: %s' % (move_ref, mismatches[:10]))
    print('  OK validación por partner: %s/%s coinciden al centavo (diff max < 0.01)' % (
        len(expected_by_pid), len(expected_by_pid)))
    return move


move_cli = build_and_post_move(REF_CLIENTES, 'customer', CUSTOMER_PARTNERS, CUSTOMER_LINES)
move_pro = build_and_post_move(REF_PROVEEDORES, 'supplier', SUPPLIER_PARTNERS, SUPPLIER_LINES)

sub('Resumen de resolución de partners')
print('  Partners creados (%s):' % len(created_partners))
for item in created_partners:
    print('    %s | cod=%s | name=%r | id=%s' % item)
print('  Partners matcheados por nombre exacto (%s):' % len(matched_by_name))
for item in matched_by_name:
    print('    %s | excel=(%s, %r) -> odoo=(id=%s, ref=%r, name=%r)' % item)
if archived_warn:
    print('  !! ADVERTENCIA partners archivados (%s): %s' % (len(archived_warn), archived_warn))

sub('Control de persistencia (DRY_RUN=%s)' % DRY_RUN)
if DRY_RUN:
    env.cr.rollback()
    print('  [DRY_RUN=True] Se ejecutó env.cr.rollback(). Ningún dato fue guardado en la base.')
    print('  Para aplicar definitivamente en la base, ejecutá con: DRY_RUN=0')
else:
    env.cr.commit()
    print('  [DRY_RUN=False] Se ejecutó env.cr.commit(). Cambios guardados en la base.')

# -*- coding: utf-8 -*-
# 01 - Actualizar en el lugar MISC/26-27/12/0001 y MISC/26-27/12/0002 al corte 17/12
# Pasa a borrador los asientos existentes, respalda conciliaciones, reemplaza solo los partners
# que cambiaron (omitiendo facturas ya cargadas en Odoo), recalcula puente, re-publica y re-concilia.
# Por defecto DRY_RUN=True (rollback). Para aplicar: DRY_RUN=0
import os
import re
from collections import defaultdict

company = get_company()
DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')
MOVE_DATE = os.environ.get('MOVE_DATE', '').strip()  # vacío = mantiene fecha actual del asiento
BRIDGE_ACC_CODE = os.environ.get('BRIDGE_ACC_CODE', '6.0.0.00.030').strip()

h('01 - ACTUALIZAR ASIENTOS DE APERTURA AL 17/12 (%s | DRY_RUN=%s)' % (company.name, DRY_RUN))

data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_apertura_1712_data.py'),
    os.path.expanduser('~/tmp/actualizar_asiento_apertura/scripts/_apertura_1712_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
if not data_file:
    raise RuntimeError('No se encontró scripts/_apertura_1712_data.py')
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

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

Move = env['account.move'].with_company(company)
Aml = env['account.move.line'].with_company(company)

def update_opening_move(orig_ref, done_ref, role, changed_partners, new_lines, all_expected):
    sub('Actualizando %s -> %s' % (orig_ref, done_ref))
    already = Move.search([('company_id', '=', company.id), ('ref', '=', done_ref), ('state', '!=', 'cancel')], limit=1)
    if already:
        print('  !! YA ACTUALIZADO: %s (id=%s). Omitido.' % (already.name, already.id))
        return already

    move = Move.search([('company_id', '=', company.id), ('ref', '=', orig_ref), ('state', '!=', 'cancel')], limit=1)
    if not move:
        raise RuntimeError('No se encontró asiento origen %s' % orig_ref)

    print('  Asiento encontrado: %s (id=%s, state=%s, date=%s, líneas=%s)' % (
        move.name, move.id, move.state, move.date, len(move.line_ids)))

    # 1. Resolver partners que cambiaron (incluye crear faltantes COMTAN/LABO63)
    pmap = {}
    amap = {}
    for cod, nom, _so, _sn in changed_partners:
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
    changed_pids = {p.id for p in pmap.values()}

    # 2. Respaldar conciliaciones actuales en move.line_ids
    saved_reconciles = []  # lista de (our_aml_id, [other_aml_ids])
    for ml in move.line_ids:
        partials = ml.matched_debit_ids | ml.matched_credit_ids
        if not partials:
            continue
        if ml.partner_id.id in changed_pids:
            raise RuntimeError('Partner %s (id=%s) tiene línea conciliada (%s) y también cambió en el Excel!' % (
                ml.partner_id.name, ml.partner_id.id, ml.name))
        others = []
        for pt in partials:
            other = pt.debit_move_id if pt.credit_move_id.id == ml.id else pt.credit_move_id
            others.append(other.id)
        saved_reconciles.append((ml.id, ml.partner_id.name, ml.name, others))
    print('  Conciliaciones respaldadas (en partners no modificados): %s líneas' % len(saved_reconciles))

    # 3. Buscar facturas reales ya cargadas en Odoo para estos partners (ej. 4 compras 16-17/12)
    existing_partner_moves = Move.search([
        ('company_id', '=', company.id),
        ('id', '!=', move.id),
        ('partner_id', 'in', list(changed_pids)),
        ('move_type', 'in', ['in_invoice', 'in_refund', 'out_invoice', 'out_refund']),
        ('state', '!=', 'cancel'),
    ])
    moves_by_pid = defaultdict(list)
    for em in existing_partner_moves:
        moves_by_pid[em.partner_id.id].append(em)

    # 4. Pasar a borrador
    if move.state == 'posted':
        move.button_draft()

    # 5. Calcular líneas a conservar vs eliminar
    cmds = []
    kept_debit = 0.0
    kept_credit = 0.0
    removed_cnt = 0
    for ml in move.line_ids:
        is_bridge = (not ml.partner_id and ml.account_id.id == bridge_acc.id)
        if is_bridge or (ml.partner_id and ml.partner_id.id in changed_pids):
            cmds.append((2, ml.id))
            removed_cnt += 1
        else:
            kept_debit = round(kept_debit + ml.debit, 2)
            kept_credit = round(kept_credit + ml.credit, 2)

    # 6. Agregar las líneas al 17/12 para los partners modificados (omitiendo facturas ya en Odoo)
    added_cnt = 0
    skipped_in_odoo = []
    for cod, _nom, label, d_vto, imp in new_lines:
        p = pmap[cod]
        acc = amap[cod]
        m_num = re.search(r'[A-Z0-9](\d{5})(\d{8})', label)
        if m_num:
            fmt_num = '%s-%s' % (m_num.group(1), m_num.group(2))
            dup_m = next((em for em in moves_by_pid.get(p.id, []) if fmt_num in (em.name or '')), None)
            if dup_m:
                skipped_in_odoo.append((cod, p.name, label, imp, dup_m.id, dup_m.name))
                continue

        if imp > 0:
            deb, cre = round(imp, 2), 0.0
        else:
            deb, cre = 0.0, round(abs(imp), 2)
        kept_debit = round(kept_debit + deb, 2)
        kept_credit = round(kept_credit + cre, 2)
        added_cnt += 1
        cmds.append((0, 0, {
            'partner_id': p.id,
            'account_id': acc.id,
            'name': label,
            'date_maturity': d_vto or str(MOVE_DATE or move.date),
            'debit': deb,
            'credit': cre,
        }))

    # 7. Nueva línea contrapartida puente 6.0.0.00.030
    net_diff = round(kept_debit - kept_credit, 2)
    b_deb, b_cre = (0.0, net_diff) if net_diff > 0 else (abs(net_diff), 0.0)
    cmds.append((0, 0, {
        'partner_id': False,
        'account_id': bridge_acc.id,
        'name': 'Contrapartida %s' % done_ref,
        'debit': b_deb,
        'credit': b_cre,
    }))

    write_vals = {'ref': done_ref, 'line_ids': cmds}
    if MOVE_DATE:
        write_vals['date'] = MOVE_DATE
    move.write(write_vals)
    move.action_post()

    if skipped_in_odoo:
        print('  Omitidas por ya existir como factura en Odoo (%s):' % len(skipped_in_odoo))
        for sk in skipped_in_odoo:
            print('    %s (%s) | %s | imp=%.2f -> ya existe [id=%s] %s' % sk)

    print('  Reemplazadas=%s | Agregadas=%s | Total líneas=%s | Déb=%.2f | Cré=%.2f | Puente=%.2f' % (
        removed_cnt, added_cnt, len(move.line_ids),
        sum(move.line_ids.mapped('debit')), sum(move.line_ids.mapped('credit')),
        b_deb - b_cre))

    # 8. Restaurar conciliaciones respaldadas
    restored = 0
    for our_id, pname, lname, other_ids in saved_reconciles:
        to_rec = Aml.browse([our_id] + other_ids).filtered(lambda l: l.exists() and not l.reconciled)
        if len(to_rec) >= 2:
            to_rec.reconcile()
            restored += 1
    print('  Conciliaciones restauradas: %s/%s' % (restored, len(saved_reconciles)))

    # 9. Validar TODOS los partners del Excel 17/12 (asiento + facturas omitidas ya en Odoo)
    # Resolver all_expected por pid
    all_by_pid = defaultdict(float)
    for cod, nom, sn in all_expected:
        p = pmap.get(cod) or resolve_partner(cod, nom, role)
        all_by_pid[p.id] = round(all_by_pid[p.id] + sn, 2)
    skipped_by_pid = defaultdict(float)
    for cod, _pname, _lbl, imp, _mid, _mname in skipped_in_odoo:
        skipped_by_pid[pmap[cod].id] = round(skipped_by_pid[pmap[cod].id] + imp, 2)

    actual_by_pid = defaultdict(float)
    for ml in move.line_ids.filtered(lambda l: l.partner_id):
        actual_by_pid[ml.partner_id.id] = round(actual_by_pid[ml.partner_id.id] + ml.balance, 2)

    bad = []
    for pid in set(all_by_pid) | set(actual_by_pid):
        exp_v = all_by_pid.get(pid, 0.0)
        expected_in_move = round(exp_v - skipped_by_pid.get(pid, 0.0), 2)
        act_v = actual_by_pid.get(pid, 0.0)
        if abs(act_v - expected_in_move) >= 0.01:
            bad.append((pid, expected_in_move, act_v))
    if bad:
        raise RuntimeError('Diferencias en validación total 17/12: %s' % bad[:10])
    print('  OK validación integral 17/12: %s/%s partners coinciden al centavo!' % (
        len(all_by_pid), len(all_by_pid)))
    return move

update_opening_move(
    'APERTURA-CLIENTES-DIM37', 'APERTURA-CLIENTES-DIM37-1712',
    'customer', CUS_CHANGED_PARTNERS, CUS_NEW_LINES, CUS_ALL_EXPECTED_1712,
)
update_opening_move(
    'APERTURA-PROVEEDORES-DIM37', 'APERTURA-PROVEEDORES-DIM37-1712',
    'supplier', SUP_CHANGED_PARTNERS, SUP_NEW_LINES, SUP_ALL_EXPECTED_1712,
)

if created_partners:
    sub('Partners creados (%s)' % len(created_partners))
    for cp in created_partners:
        print('  %s | cod=%s | name=%r | id=%s' % cp)

sub('Control de persistencia (DRY_RUN=%s)' % DRY_RUN)
if DRY_RUN:
    env.cr.rollback()
    print('  [DRY_RUN=True] Se ejecutó env.cr.rollback(). Ningún dato fue modificado.')
    print('  Para aplicar definitivamente: DRY_RUN=0')
else:
    env.cr.commit()
    print('  [DRY_RUN=False] Se ejecutó env.cr.commit(). Asientos actualizados en la base.')

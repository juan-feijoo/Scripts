# -*- coding: utf-8 -*-
# 01 - Auditoría de partners nuevos y movimientos de hoy en Odoo para el delta 15/12 -> 17/12 (solo lectura)
import os
import re

company = get_company()
h('01 - AUDITORÍA DELTA 15/12 -> 17/12 EN PRODUCCIÓN (%s)' % company.name)

data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_delta_data.py'),
    os.path.expanduser('~/tmp/delta_saldos_1712/scripts/_delta_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
if not data_file:
    raise RuntimeError('No se encontró scripts/_delta_data.py')
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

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

def check_partners(label, plist):
    sub('%s (%s partners con cambios)' % (label, len(plist)))
    matched = {}
    missing = []
    multi = []
    for cod, nom, so, sn, delta in plist:
        ms = by_ref.get(cod.upper(), [])
        via = 'ref'
        if not ms:
            ms = by_name.get(norm(nom), [])
            via = 'name'
        if len(ms) == 1:
            matched[cod] = (ms[0], via, so, sn, delta)
            if via == 'name':
                print('  [MATCH NOMBRE] %-8s %-40s -> id=%s ref=%r' % (cod, nom[:40], ms[0].id, ms[0].ref))
        elif len(ms) > 1:
            multi.append((cod, nom, [(m.id, m.ref, m.name) for m in ms]))
        else:
            missing.append((cod, nom, so, sn, delta))
    print('  Matcheados: %s | Faltantes (a crear): %s | Duplicados: %s' % (len(matched), len(missing), len(multi)))
    for m in missing:
        print('  [FALTA CREAR] %-8s %-45s viejo=%12.2f nuevo=%12.2f delta=%12.2f' % m)
    for d in multi:
        print('  [DUPLICADO]   %s %s -> %s' % d)
    return matched

sup_m = check_partners('PROVEEDORES DELTA', SUPPLIER_DELTA_PARTNERS)
cus_m = check_partners('CLIENTES DELTA', CUSTOMER_DELTA_PARTNERS)

sub('Verificación de colisiones: actividad en Odoo hoy sobre partners del delta')
Move = env['account.move'].with_company(company)
Pay = env['account.payment'].with_company(company)
Aml = env['account.move.line'].with_company(company)

ap_moves = Move.search([
    ('company_id', '=', company.id),
    ('ref', 'in', ['APERTURA-CLIENTES-DIM37', 'APERTURA-PROVEEDORES-DIM37']),
    ('state', '=', 'posted'),
])

delta_pids = {v[0].id for v in sup_m.values()} | {v[0].id for v in cus_m.values()}

# 1. Líneas de apertura ya conciliadas en esos partners
rec_lines = Aml.search([
    ('move_id', 'in', ap_moves.ids),
    ('partner_id', 'in', list(delta_pids)),
    '|', ('reconciled', '=', True), ('amount_residual', '!=', 0),
])
changed_res = [l for l in rec_lines if abs(l.amount_residual - l.balance) >= 0.01 or l.reconciled]
print('  Líneas de MISC/0001-0002 ya conciliadas (parcial/total) en partners del delta: %s' % len(changed_res))
for l in changed_res:
    print('    [pid=%s] %s | %s | balance=%.2f residual=%.2f rec=%s' % (
        l.partner_id.id, l.partner_id.name[:35], l.name[:40], l.balance, l.amount_residual, l.reconciled))

# 2. Otros asientos/pagos en Odoo sobre esos partners (excluyendo apertura y nuestros cheques en borrador)
other_moves = Move.search([
    ('company_id', '=', company.id),
    ('id', 'not in', ap_moves.ids),
    ('partner_id', 'in', list(delta_pids)),
    ('state', '!=', 'cancel'),
])
# Excluir asientos de nuestros 51 cheques de terceros que fueron a 6.0.0.00.030
real_other_moves = other_moves.filtered(lambda m: not any(
    l.account_id.code == '6.0.0.00.030' for l in m.line_ids
) and not (m.payment_ids and all((p.memo or '').startswith(('Cheque Tercero NroInt ', 'Cheque Propio Chq ')) for p in m.payment_ids)))

print('  Otros asientos reales en Odoo sobre partners del delta: %s' % len(real_other_moves))
for m in real_other_moves[:30]:
    print('    [move id=%s] %s | %s | state=%s | partner=%s | total=%.2f' % (
        m.id, m.name, m.date, m.state, m.partner_id.name[:30], m.amount_total))

other_pays = Pay.search([
    ('company_id', '=', company.id),
    ('partner_id', 'in', list(delta_pids)),
    ('state', '!=', 'cancel'),
    ('memo', 'not like', 'Cheque Tercero NroInt %'),
    ('memo', 'not like', 'Cheque Propio Chq %'),
])
print('  Pagos manuales en Odoo sobre partners del delta: %s' % len(other_pays))
for p in other_pays[:30]:
    print('    [pay id=%s] %s | %s | state=%s | partner=%s | amount=%.2f' % (
        p.id, p.name, p.date, p.state, p.partner_id.name[:30], p.amount))

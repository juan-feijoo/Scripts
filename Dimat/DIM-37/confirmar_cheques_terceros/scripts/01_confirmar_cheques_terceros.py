# -*- coding: utf-8 -*-
# 01 - Confirmar cheques de terceros importados en CSH2 sin deuda y con cuenta puente 6.0.0.00.030
# NO toca cheques propios (BNK3) ni pagos manuales ajenos a la importación.
# Por defecto DRY_RUN=True (rollback). Para aplicar: DRY_RUN=0
import os

company = get_company()
DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')
THIRD_ACC_CODE = os.environ.get('THIRD_ACC_CODE', '1.1.1.01.002').strip()
BRIDGE_ACC_CODE = os.environ.get('BRIDGE_ACC_CODE', '6.0.0.00.030').strip()

h('01 - CONFIRMAR CHEQUES TERCEROS IMPORTADOS EN CSH2 (%s | DRY_RUN=%s)' % (
    company.name, DRY_RUN))

Account = env['account.account'].with_company(company)
acc_domain_co = [('company_ids', 'in', [company.id])] if has_field('account.account', 'company_ids') else []
third_acc = Account.search([('code', '=', THIRD_ACC_CODE)] + acc_domain_co, limit=1)
bridge_acc = Account.search([('code', '=', BRIDGE_ACC_CODE)] + acc_domain_co, limit=1)
if not third_acc:
    raise RuntimeError('No se encontró cuenta %s' % THIRD_ACC_CODE)
if not bridge_acc:
    raise RuntimeError('No se encontró cuenta puente %s' % BRIDGE_ACC_CODE)

print('Cuenta Débito (cartera): [id=%s] %s - %s (type=%s)' % (
    third_acc.id, third_acc.code, third_acc.name, third_acc.account_type))
print('Cuenta Crédito (puente): [id=%s] %s - %s (type=%s)' % (
    bridge_acc.id, bridge_acc.code, bridge_acc.name, bridge_acc.account_type))

Pay = env['account.payment'].with_company(company)
all_csh2_drafts = Pay.search([
    ('company_id', '=', company.id),
    ('journal_id.code', '=', 'CSH2'),
    ('payment_type', '=', 'inbound'),
    ('state', '=', 'draft'),
], order='id')

targets = all_csh2_drafts.filtered(lambda p: (p.memo or '').startswith('Cheque Tercero NroInt '))
others = all_csh2_drafts - targets

print('Borradores totales en CSH2: %s | De nuestra importación (a procesar): %s | Otros (se omiten): %s' % (
    len(all_csh2_drafts), len(targets), len(others)))
for o in others:
    print('  Omitido [id=%s] partner=%s amount=%.2f memo=%r' % (
        o.id, o.partner_id.name, o.amount, o.memo))

sub('Procesando %s pagos de cheques de terceros' % len(targets))
processed = 0
sum_total = 0.0

for pay in targets:
    # 1. Eliminar cualquier deuda pre-cargada en to_pay_move_line_ids
    if has_field('account.payment', 'to_pay_move_line_ids') and pay.to_pay_move_line_ids:
        pay.write({'to_pay_move_line_ids': [(5, 0, 0)]})

    # 2. Actualizar outstanding_account_id al configurado en el método (1.1.1.01.002)
    pay._compute_outstanding_account_id()

    # 3. Postear pago (asigna RE-X y genera move_id)
    pay.action_post()
    if not pay.move_id:
        raise RuntimeError('Pago id=%s (%s) quedó sin move_id tras action_post' % (pay.id, pay.name))

    # 4. Pasar a borrador para reasignar la línea contrapartida a 6.0.0.00.030 (y asegurar 1.1.1.01.002)
    pay.action_draft()
    m = pay.move_id

    liq_lines = m.line_ids.filtered(lambda l: l.debit > 0)
    ctr_lines = m.line_ids.filtered(lambda l: l.credit > 0)
    if len(liq_lines) != 1 or len(ctr_lines) != 1:
        raise RuntimeError('Asiento %s (pay id=%s) tiene líneas inesperadas: %s' % (
            m.name, pay.id, [(l.account_id.code, l.debit, l.credit) for l in m.line_ids]))

    cmds = []
    if liq_lines[0].account_id.id != third_acc.id:
        cmds.append((1, liq_lines[0].id, {'account_id': third_acc.id}))
    if ctr_lines[0].account_id.id != bridge_acc.id:
        cmds.append((1, ctr_lines[0].id, {'account_id': bridge_acc.id}))
    if cmds:
        m.with_context(skip_invoice_sync=True).write({'line_ids': cmds})

    # 5. Volver a confirmar el pago y verificar resultado idéntico a RE-X 0001-00000004/5/6
    if has_field('account.payment', 'to_pay_move_line_ids') and pay.to_pay_move_line_ids:
        pay.write({'to_pay_move_line_ids': [(5, 0, 0)]})
    pay.action_post()

    # Verificaciones estrictas por cada pago
    m = pay.move_id
    if pay.state != 'paid' or m.state != 'posted':
        raise RuntimeError('Estado inválido en %s (id=%s): pay=%s move=%s' % (
            pay.name, pay.id, pay.state, m.state))
    liq_lines = m.line_ids.filtered(lambda l: l.debit > 0)
    ctr_lines = m.line_ids.filtered(lambda l: l.credit > 0)
    if liq_lines[0].account_id.id != third_acc.id or ctr_lines[0].account_id.id != bridge_acc.id:
        raise RuntimeError('Cuentas incorrectas tras post en %s: %s' % (
            pay.name, [(l.account_id.code, l.debit, l.credit) for l in m.line_ids]))
    if has_field('account.payment', 'to_pay_move_line_ids') and pay.to_pay_move_line_ids:
        raise RuntimeError('Quedó deuda vinculada en %s: %s' % (pay.name, pay.to_pay_move_line_ids.ids))
    for chk in pay.l10n_latam_new_check_ids:
        if chk.payment_state != 'paid' or chk.current_journal_id.id != pay.journal_id.id:
            raise RuntimeError('Estado cheque inválido en %s (chk=%s): state=%s j=%s' % (
                pay.name, chk.name, chk.payment_state, chk.current_journal_id.code))

    processed += 1
    sum_total = round(sum_total + pay.amount, 2)
    if processed <= 5 or processed == len(targets):
        print('  OK [%2d/%2d] %s | %s | %.2f | deb=%s cre=%s' % (
            processed, len(targets), pay.name, pay.partner_id.name[:30], pay.amount,
            liq_lines[0].account_id.code, ctr_lines[0].account_id.code))

print('\nTotal procesados: %s | Suma total: %.2f' % (processed, sum_total))

sub('Control de persistencia (DRY_RUN=%s)' % DRY_RUN)
if DRY_RUN:
    env.cr.rollback()
    print('  [DRY_RUN=True] Se ejecutó env.cr.rollback(). Ningún dato fue modificado.')
    print('  Para aplicar definitivamente, ejecutá con: DRY_RUN=0')
else:
    env.cr.commit()
    print('  [DRY_RUN=False] Se ejecutó env.cr.commit(). Pagos confirmados en la base.')

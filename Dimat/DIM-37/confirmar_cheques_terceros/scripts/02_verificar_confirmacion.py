# -*- coding: utf-8 -*-
# 02 - Verificación de CSH2, cuenta puente y BNK3 sin tocar (solo lectura)
company = get_company()
h('02 - VERIFICACIÓN POST-CONFIRMACIÓN CHEQUES TERCEROS (%s)' % company.name)

Pay = env['account.payment'].with_company(company)

sub('Pagos de terceros importados (CSH2, memo "Cheque Tercero NroInt ...")')
imp_pays = Pay.search([
    ('company_id', '=', company.id),
    ('journal_id.code', '=', 'CSH2'),
    ('payment_type', '=', 'inbound'),
    ('memo', '=like', 'Cheque Tercero NroInt %'),
])
by_st = {}
sum_by_st = {}
wrong_acc = []
for p in imp_pays:
    by_st[p.state] = by_st.get(p.state, 0) + 1
    sum_by_st[p.state] = round(sum_by_st.get(p.state, 0.0) + p.amount, 2)
    if p.state == 'paid' and p.move_id:
        accs = sorted((l.account_id.code, round(l.debit, 2), round(l.credit, 2)) for l in p.move_id.line_ids)
        codes = {l.account_id.code for l in p.move_id.line_ids}
        if codes != {'1.1.1.01.002', '6.0.0.00.030'}:
            wrong_acc.append((p.name, accs))
print('  Total importados: %s | Estados: %s | Sumas: %s' % (len(imp_pays), by_st, sum_by_st))
print('  Con cuentas distintas a {1.1.1.01.002, 6.0.0.00.030}: %s %s' % (len(wrong_acc), wrong_acc[:5]))

sub('Cheques propios BNK3 (deben seguir en borrador sin tocar)')
bnk3 = Pay.search([
    ('company_id', '=', company.id),
    ('journal_id.code', '=', 'BNK3'),
    ('payment_type', '=', 'outbound'),
])
st_bnk3 = {}
for p in bnk3:
    st_bnk3[p.state] = st_bnk3.get(p.state, 0) + 1
print('  Total BNK3: %s | Estados: %s | Suma=%.2f' % (len(bnk3), st_bnk3, sum(bnk3.mapped('amount'))))

sub('Saldo de cuenta puente 6.0.0.00.030')
bridge = env['account.account'].with_company(company).search([('code', '=', '6.0.0.00.030')], limit=1)
if bridge:
    amls = env['account.move.line'].with_company(company).search([
        ('company_id', '=', company.id),
        ('account_id', '=', bridge.id),
        ('parent_state', '=', 'posted'),
    ])
    print('  Cuenta [id=%s] %s | apuntes posted=%s | saldo=%.2f' % (
        bridge.id, bridge.name, len(amls), sum(amls.mapped('balance'))))

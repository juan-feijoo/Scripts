# -*- coding: utf-8 -*-
# 01 - Importación de cheques de terceros y propios como pagos en borrador
# Por defecto corre en DRY_RUN=True (hace rollback al final).
# Para confirmar cambios en DB: DRY_RUN=0 odoo-bin shell ...
import os
import re

company = get_company()
DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')
PAYMENT_DATE = os.environ.get('PAYMENT_DATE', '2026-12-16').strip()
THIRD_JOURNAL_CODE = os.environ.get('THIRD_JOURNAL_CODE', 'CSH2').strip()
OWN_JOURNAL_CODE = os.environ.get('OWN_JOURNAL_CODE', 'BNK3').strip()

h('01 - IMPORTACIÓN DE CHEQUES EN BORRADOR (%s | DRY_RUN=%s | DATE=%s)' % (
    company.name, DRY_RUN, PAYMENT_DATE))

data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_cheques_data.py'),
    os.path.expanduser('~/tmp/importacion_cheques/scripts/_cheques_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
if not data_file:
    raise RuntimeError('No se encontró scripts/_cheques_data.py en: %s' % data_paths)
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

print('Dataset cargado: %s cheques de terceros, %s cheques propios (>= 2026-12-16)' % (
    len(TERCEROS_CHEQUES), len(PROPIOS_CHEQUES)))

# 1. Diarios y métodos de pago
Journal = env['account.journal'].with_company(company)
MethodLine = env['account.payment.method.line']

j_third = Journal.search([('company_id', '=', company.id), ('code', '=', THIRD_JOURNAL_CODE)], limit=1)
if not j_third:
    raise RuntimeError('No se encontró diario %s para cheques de terceros' % THIRD_JOURNAL_CODE)
ml_third = MethodLine.search([
    ('journal_id', '=', j_third.id),
    ('payment_type', '=', 'inbound'),
    ('code', '=', 'new_third_party_checks'),
], limit=1)
if not ml_third:
    raise RuntimeError('No se encontró método inbound new_third_party_checks en %s' % j_third.code)

j_own = Journal.search([('company_id', '=', company.id), ('code', '=', OWN_JOURNAL_CODE)], limit=1)
if not j_own:
    raise RuntimeError('No se encontró diario %s para cheques propios' % OWN_JOURNAL_CODE)
ml_own = MethodLine.search([
    ('journal_id', '=', j_own.id),
    ('payment_type', '=', 'outbound'),
    ('code', '=', 'own_checks'),
], limit=1)
if not ml_own:
    raise RuntimeError('No se encontró método outbound own_checks en %s' % j_own.code)

print('Terceros -> Diario [%s] %s | Método [%s] %s' % (j_third.id, j_third.code, ml_third.id, ml_third.name))
print('Propios  -> Diario [%s] %s | Método [%s] %s' % (j_own.id, j_own.code, ml_own.id, ml_own.name))

# 2. Mapa de bancos por BIC
BANK_BIC_MAP = {
    '004': 'BANCOGALICIA',
    '011': 'BNA',
    '014': 'BAPROPAGOS',
    '017': 'BANCOFRANCES',
    '027': 'SUPERVIELLE',
    '072': 'SANTANDERRIO',
    '191': 'BANCOCREDICOOP',
    '285': 'MACRO',
}
Bank = env['res.bank']
bank_by_code = {}
for cod, bic in BANK_BIC_MAP.items():
    b = Bank.search([('bic', '=', bic)], limit=1)
    if not b:
        raise RuntimeError('No se encontró res.bank con bic=%s (cod=%s)' % (bic, cod))
    bank_by_code[cod] = b

# 3. Mapa de clientes por nombre normalizado
def norm(s):
    s = (s or '').upper().strip()
    s = re.sub(r'[.,]+', ' ', s)
    return re.sub(r'\s+', ' ', s)

Partner = env['res.partner'].with_company(company).with_context(active_test=False)
all_p = Partner.search(['|', ('company_id', '=', False), ('company_id', '=', company.id)])
by_name = {}
for p in all_p:
    by_name.setdefault(norm(p.name), []).append(p)

Pay = env['account.payment'].with_company(company)
Check = env['l10n_latam.check'].with_company(company)

# 4. Importar Cheques de Terceros (En Cartera -> borrador)
sub('Importando Cheques de Terceros (%s)' % len(TERCEROS_CHEQUES))
created_t = 0
skipped_t = 0
sum_t = 0.0

for fecha_pago, nro_chk, cod_bco, nom_bco, raz, imp, nro_int in TERCEROS_CHEQUES:
    ms = by_name.get(norm(raz), [])
    if len(ms) != 1:
        raise RuntimeError('Cliente no único para cheque %s (%r): %s' % (nro_chk, raz, ms))
    partner = ms[0]
    bank = bank_by_code[cod_bco]

    existing = Check.search([
        ('company_id', '=', company.id),
        ('name', '=', nro_chk),
        ('bank_id', '=', bank.id),
        ('amount', '=', imp),
        ('payment_date', '=', fecha_pago),
    ], limit=1)
    if existing and existing.payment_id.state != 'cancel':
        skipped_t += 1
        sum_t = round(sum_t + imp, 2)
        continue

    memo = 'Cheque Tercero NroInt %s | %s' % (nro_int, raz)
    pvals = {
        'payment_type': 'inbound',
        'partner_type': 'customer',
        'partner_id': partner.id,
        'journal_id': j_third.id,
        'payment_method_line_id': ml_third.id,
        'date': PAYMENT_DATE,
        'amount': imp,
        'memo': memo,
        'l10n_latam_new_check_ids': [(0, 0, {
            'name': nro_chk,
            'payment_date': fecha_pago,
            'amount': imp,
            'bank_id': bank.id,
            'issuer_vat': partner.vat or '',
            'memo': 'NroInt %s' % nro_int,
        })],
    }
    pay = Pay.create(pvals)
    if pay.state != 'draft' or len(pay.l10n_latam_new_check_ids) != 1 or abs(pay.amount - imp) >= 0.01:
        raise RuntimeError('Validación fallida en cheque tercero %s: state=%s chks=%s amount=%s' % (
            nro_chk, pay.state, len(pay.l10n_latam_new_check_ids), pay.amount))
    created_t += 1
    sum_t = round(sum_t + imp, 2)

print('  Terceros creados=%s | omitidos=%s | suma=%.2f' % (created_t, skipped_t, sum_t))

# 5. Importar Cheques Propios (>= 2026-12-16, Al Cobro -> borrador sin partner)
sub('Importando Cheques Propios (%s)' % len(PROPIOS_CHEQUES))
created_p = 0
skipped_p = 0
sum_p = 0.0
comp_vat = company.partner_id.vat or ''

for fecha_pago, nro_chk, cod_bco, nom_bco, chequera, imp in PROPIOS_CHEQUES:
    bank = bank_by_code[cod_bco]
    existing = Check.search([
        ('company_id', '=', company.id),
        ('name', '=', nro_chk),
        ('bank_id', '=', bank.id),
        ('amount', '=', imp),
        ('payment_date', '=', fecha_pago),
    ], limit=1)
    if existing and existing.payment_id.state != 'cancel':
        skipped_p += 1
        sum_p = round(sum_p + imp, 2)
        continue

    memo = 'Cheque Propio Chq %s | Chequera %s' % (nro_chk, chequera)
    pvals = {
        'payment_type': 'outbound',
        'partner_type': 'supplier',
        'partner_id': False,
        'journal_id': j_own.id,
        'payment_method_line_id': ml_own.id,
        'date': PAYMENT_DATE,
        'amount': imp,
        'memo': memo,
        'l10n_latam_new_check_ids': [(0, 0, {
            'name': nro_chk,
            'payment_date': fecha_pago,
            'amount': imp,
            'bank_id': bank.id,
            'issuer_vat': comp_vat,
            'memo': 'Chequera %s' % chequera,
        })],
    }
    pay = Pay.create(pvals)
    if pay.state != 'draft' or len(pay.l10n_latam_new_check_ids) != 1 or abs(pay.amount - imp) >= 0.01:
        raise RuntimeError('Validación fallida en cheque propio %s: state=%s chks=%s amount=%s' % (
            nro_chk, pay.state, len(pay.l10n_latam_new_check_ids), pay.amount))
    created_p += 1
    sum_p = round(sum_p + imp, 2)

print('  Propios creados=%s | omitidos=%s | suma=%.2f' % (created_p, skipped_p, sum_p))

sub('Verificación global de totales')
exp_t = round(sum(x[5] for x in TERCEROS_CHEQUES), 2)
exp_p = round(sum(x[5] for x in PROPIOS_CHEQUES), 2)
print('  Terceros: actual=%.2f | esperado=%.2f | diff=%.2f' % (sum_t, exp_t, sum_t - exp_t))
print('  Propios : actual=%.2f | esperado=%.2f | diff=%.2f' % (sum_p, exp_p, sum_p - exp_p))

sub('Control de persistencia (DRY_RUN=%s)' % DRY_RUN)
if DRY_RUN:
    env.cr.rollback()
    print('  [DRY_RUN=True] Se ejecutó env.cr.rollback(). Ningún dato fue guardado en la base.')
    print('  Para aplicar definitivamente, ejecutá con: DRY_RUN=0')
else:
    env.cr.commit()
    print('  [DRY_RUN=False] Se ejecutó env.cr.commit(). Cheques en borrador guardados en la base.')

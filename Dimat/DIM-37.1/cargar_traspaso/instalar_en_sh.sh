#!/bin/bash
mkdir -p ~/tmp/cargar_traspaso && cd ~/tmp/cargar_traspaso
cat > ~/tmp/cargar_traspaso/crear_asiento_traspaso_1712.py <<'__EOF_TRASPASO__'
# -*- coding: utf-8 -*-
# Crea las 4 cuentas faltantes (si no existen) y el asiento BORRADOR (draft)
# de traspaso de saldos al 2026-12-17 (Opción B: 106 líneas Excel + 4 líneas reversa apertura).
#
# USO EN ODOO.SH:
#   Simulación (NO guarda nada, hace rollback):
#     odoo-bin shell -d $PGDATABASE --no-http --log-level=warn < ~/tmp/cargar_traspaso/crear_asiento_traspaso_1712.py
#   Ejecución real (crea las 4 cuentas + el asiento en BORRADOR/draft y hace commit):
#     DRY_RUN=0 odoo-bin shell -d $PGDATABASE --no-http --log-level=warn < ~/tmp/cargar_traspaso/crear_asiento_traspaso_1712.py
import os
from decimal import Decimal, ROUND_HALF_UP

DRY_RUN = os.environ.get('DRY_RUN', '1') not in ('0', 'false', 'False', 'no', 'NO')
MOVE_DATE = '2026-12-17'
MOVE_REF = 'TRASPASO-SALDOS-17-12-2026'
JOURNAL_CODE = 'MISC'

# 4 cuentas del Excel que NO existen en Odoo (verificadas por código y por nombre)
MISSING_ACCOUNTS = [
    ('2.1.2.01.06', 'PRESTAMO CIUDAD', 'liability_current'),
    ('2.1.3.05.00', 'CARGAS FISCALES A PAGAR', 'liability_current'),
    ('4.2.3.36.00', 'Energia Electrica', 'expense'),
    ('4.2.3.41.00', 'Impuesto Inmobiliario', 'expense'),
]

# 106 cuentas de "Sumas y saldos para traspaso.xlsx" -> (odoo_code, label, saldo_debe_menos_haber)
EXCEL_LINES = [
    ('1.1.1.01.01', 'Caja Administracion', '262344309.99'),
    ('1.1.1.01.04', 'Valores a depositar', '-242670140.21'),
    ('1.1.1.02.01', 'Banco Galicia Cta.Cte', '750288712.49'),
    ('1.1.1.02.02', 'Banco Crediccop', '2184457.20'),
    ('1.1.1.02.03', 'Banco de la Nación Argentina', '121327.20'),
    ('1.1.1.02.04', 'Banco Santander', '-6636342.57'),
    ('1.1.1.02.05', 'Banco Ciudad', '87667997.25'),
    ('1.1.1.02.06', 'Banco Macro', '800000.00'),
    ('1.1.1.02.07', 'Banco de la Provincia de Buenos Aires', '274236998.47'),
    ('1.1.1.02.08', 'Banco BBVA', '36476171.61'),
    ('1.1.1.02.09', 'Billetera Virtual', '-1635688.12'),
    ('1.1.3.01.00', 'Deudores por Ventas', '1779720311.53'),
    ('1.1.3.03.00', 'Compensación', '-2602044.24'),
    ('1.1.4.01.01', 'GCIAS- Retenciones a Favor', '98655170.43'),
    ('1.1.4.01.02', 'GCIAS- Anticipos', '37081245.32'),
    ('1.1.4.01.04', 'IVA - Créditos Fiscales', '-860821641.07'),
    ('1.1.4.01.05', 'IVA - Retenciones a Favor', '-1722497.05'),
    ('1.1.4.01.06', 'IVA - Percepciones a Favor', '-17197785.72'),
    ('1.1.4.01.08', 'IVA - Saldo DDJJ Libre Disponiblidad', '8530000.00'),
    ('1.1.4.01.09', 'IIBB - Retenciones a Favor', '-9475219.65'),
    ('1.1.4.01.10', 'IIBB - Percepciones a Favor', '13497909.81'),
    ('1.1.4.01.11', 'IIBB - Saldo a Favor', '6200656.00'),
    ('1.1.4.01.12', 'SUSS Retenciones a Favor', '19065467.86'),
    ('1.1.4.01.14', 'Otros Creditos', '-125683291.73'),
    ('1.1.4.01.15', 'Impuesto Ley 25413', '2029869.27'),
    ('1.1.4.01.16', 'SIRCREB', '9920567.80'),
    ('1.1.4.01.17', 'IG Saldo a Favor', '-28709039.81'),
    ('1.1.4.01.19', 'Percepción Rio Negro', '46060.00'),
    ('1.1.4.01.20', 'Percepción Santa Fe', '7267948.33'),
    ('1.1.4.01.21', 'Retencion tasa municipal Est. Echeverria.', '1093491.84'),
    ('1.1.4.03.02', 'Honorarios Directores', '28000000.00'),
    ('1.1.5.01.00', 'Mercaderías', '348756900.00'),
    ('1.1.6.01.00', 'Rodados', '2541206.46'),
    ('1.1.6.01.01', 'Inversiones', '173568000.00'),
    ('1.1.6.01.02', 'Inmuebles', '26568000.00'),
    ('1.1.6.01.03', 'Mejoras Inmueble', '47339465.80'),
    ('1.2.0.40.11', 'Obras en curso', '25859337.58'),
    ('2.1.1.01.00', 'Proveedores', '279961910.60'),
    ('2.1.2.01.01', 'Banco Galicia Cheque Dif.', '-7306770.92'),
    ('2.1.2.01.02', 'Préstamo Galicia', '-321230418.49'),
    ('2.1.2.01.04', 'PRESTAMO BBVA', '-66561721.71'),
    ('2.1.2.01.05', 'LEASING BBVA', '8830587.32'),
    ('2.1.2.01.06', 'PRESTAMO CIUDAD', '-91600000.00'),
    ('2.1.2.02.01', 'Tarjeta de credito corporativas', '-98457426.38'),
    ('2.1.2.03.01', 'Préstamo Santander', '-107111060.27'),
    ('2.1.2.03.02', 'Deudas Bancarias', '-307152914.45'),
    ('2.1.3.01.02', 'GCIAS - SICORE a Depositar', '8736208.57'),
    ('2.1.3.03.01', 'IVA - Saldo DDJJ a Pagar', '-7132317.92'),
    ('2.1.3.03.03', 'IVA - Debito Fiscal', '507083024.34'),
    ('2.1.3.04.01', 'IIBB - Saldo DDJJ a PAgar', '1101834.79'),
    ('2.1.3.04.02', 'IIBB - Retenciones a Depositar', '10352115.31'),
    ('2.1.3.04.03', 'IIBB - Percepciones a Depositar', '24627598.47'),
    ('2.1.3.04.04', 'Planes Facilidades de Pagos AFIP', '-100521068.06'),
    ('2.1.3.05.00', 'CARGAS FISCALES A PAGAR', '14176616.94'),
    ('2.1.4.01.00', 'Sueldos a pagar', '-33328499.00'),
    ('2.1.4.02.00', 'SUSS a Pagar', '55907101.77'),
    ('2.1.4.04.00', 'Sindicato a pagar', '14100.52'),
    ('2.1.4.05.00', 'ART A PAGAR', '7754856.52'),
    ('3.3.0.01.00', 'Capital', '-12000.00'),
    ('3.3.0.02.00', 'Resultados No Asignados', '-909739934.94'),
    ('3.3.0.02.03', 'Resultado Acumulados', '-933659716.97'),
    ('4.1.1.01.00', 'Ventas de Mercaderías', '-2955609250.64'),
    ('4.1.2.02.00', 'Redondeo', '533.39'),
    ('4.2.1.00.01', 'Compras', '1408910892.45'),
    ('4.2.1.00.03', 'Descuentos Obtenidos', '-22615345.57'),
    ('4.2.2.00.01', 'Gastos de Combustible', '6111997.37'),
    ('4.2.2.00.02', 'descuentos otorgados', '183589.57'),
    ('4.2.2.00.04', 'Gastos de seguros', '3377476.30'),
    ('4.2.2.00.06', 'Gastos de estacionamiento', '56100.00'),
    ('4.2.2.00.07', 'Ingresos Brutos', '62085400.94'),
    ('4.2.2.00.08', 'Fletes', '3082105.03'),
    ('4.2.2.00.09', 'Peaje', '1675953.72'),
    ('4.2.2.00.10', 'Gastos mantenimiento rodado', '632161.73'),
    ('4.2.2.00.11', 'Gastos rodados', '854427.11'),
    ('4.2.2.01.20', 'GS. Capacitación del Personal', '2239034.00'),
    ('4.2.3.10.00', 'Honorarios', '37730188.92'),
    ('4.2.3.10.01', 'COLEGIO FARMACEUTICOS', '2732360.77'),
    ('4.2.3.10.02', 'Honorarios Directores', '129500000.00'),
    ('4.2.3.10.03', 'Gastos Vs. a Rendir', '59364819.06'),
    ('4.2.3.11.00', 'Gastos Generales', '132754260.81'),
    ('4.2.3.13.00', 'Gastos Bancarios', '37933105.96'),
    ('4.2.3.17.00', 'Intereses', '122430675.37'),
    ('4.2.3.18.00', 'Gastos de Libreria', '90800.00'),
    ('4.2.3.23.00', 'Gastos de telefonia movil', '3100904.29'),
    ('4.2.3.25.00', 'Impuestos Tasas y Contribuciones', '1004622.92'),
    ('4.2.3.26.00', 'Sindicato', '6560810.00'),
    ('4.2.3.26.000', 'Viaticos', '7328503.30'),
    ('4.2.3.27.00', 'Impuesto Ley', '5353969.15'),
    ('4.2.3.28.00', 'Servicios Oficina', '39870501.20'),
    ('4.2.3.30.00', 'Sellos', '3614323.62'),
    ('4.2.3.30.03', 'GS.LIMPIEZA DE EDIFICIO', '10051918.45'),
    ('4.2.3.36.00', 'Energia Electrica', '5096783.66'),
    ('4.2.3.37.00', 'Otros Impuestos', '3820315.00'),
    ('4.2.3.38.00', 'INTERESES IMPOSITIVOS', '13451145.48'),
    ('4.2.3.39.00', 'A.B.L.', '7156491.00'),
    ('4.2.3.41.00', 'Impuesto Inmobiliario', '986610.30'),
    ('4.2.3.42.00', 'Seguridad e Higiene', '47874666.17'),
    ('4.2.3.43.00', 'OSDE', '19478425.09'),
    ('4.2.3.45.00', 'AYSA', '219439.52'),
    ('4.2.3.46.00', 'Metrogas', '198450.39'),
    ('4.2.3.47.00', 'Autonomos', '282493.96'),
    ('4.2.3.48.00', 'BS. PERSONALES, ACCIONES o PARTICIPACIONES', '5243267.70'),
    ('4.2.3.51.00', 'Donaciones', '4804070.50'),
    ('4.2.3.52.00', 'Publicidad y propaganda', '6040000.00'),
    ('4.2.3.54.00', 'Gs. Representacion a Rendir', '87441313.93'),
    ('4.2.4.00.01', 'Diferencia de Cambio', '59689.97'),
]

# Reversa explícita de los auxiliares ya cargados el 16-17/12/2026 (Opción B)
# Cancela exactamente la cuenta puente 6.0.0.00.030 (-2,448,413,713.71 -> 0.00)
# sin tocar los 4 asientos conciliados ni ensuciar los auxiliares vivos.
REVERSAL_LINES = [
    ('6.0.0.00.030', 'Reversa puente apertura Clientes/Proveedores/Valores', '2448413713.71'),
    ('1.1.1.01.04',  'Reversa apertura Cheques Terceros (ya en 1.1.1.01.002)', '-222890896.12'),
    ('1.1.3.01.00',  'Reversa apertura Deudores por Ventas (ya en 1.1.3.01.010)', '-2726711545.50'),
    ('2.1.1.01.00',  'Reversa apertura Proveedores (ya en 2.1.1.01.010)', '501188727.91'),
]

def q2(x):
    return Decimal(str(x)).quantize(Decimal('0.01'), rounding=ROUND_HALF_UP)

print('=' * 90)
print('CARGA ASIENTO TRASPASO AL %s | DRY_RUN=%s' % (MOVE_DATE, DRY_RUN))
print('=' * 90)

company = env['res.company'].search([('name', 'ilike', 'DROGUERIA DIMAT')], limit=1)
if not company:
    raise SystemExit('ERROR: No se encontró la compañía DROGUERIA DIMAT SA')
print('Compañía: %s (id=%d) | Moneda: %s' % (company.name, company.id, company.currency_id.name))

# Idempotencia: no duplicar si ya existe
existing = env['account.move'].search([('company_id', '=', company.id), ('ref', '=', MOVE_REF)])
if existing:
    raise SystemExit('ALERTA: Ya existe asiento con ref=%s -> %s (state=%s). Abortando.' % (
        MOVE_REF, existing.mapped('id'), existing.mapped('state')))

journal = env['account.journal'].search([('company_id', '=', company.id), ('code', '=', JOURNAL_CODE)], limit=1)
if not journal:
    raise SystemExit('ERROR: No se encontró diario %s' % JOURNAL_CODE)
print('Diario: %s (%s, id=%d)' % (journal.name, journal.code, journal.id))

# Helper Odoo 17/18/19 para buscar/crear cuentas
Account = env['account.account'].with_company(company).with_context(active_test=False)
use_company_ids = 'company_ids' in Account._fields

def find_acc(code):
    dom = [('code', '=', code)]
    if use_company_ids:
        dom.append(('company_ids', 'in', [company.id]))
    else:
        dom.append(('company_id', '=', company.id))
    return Account.search(dom, limit=1)

# 1. Crear cuentas faltantes
created_accs = []
for code, name, atype in MISSING_ACCOUNTS:
    acc = find_acc(code)
    if acc:
        print('  [EXISTE] %s -> id=%d %s (%s)' % (code, acc.id, acc.name, acc.account_type))
    else:
        vals = {
            'code': code,
            'name': name,
            'account_type': atype,
            'reconcile': False,
        }
        if use_company_ids:
            vals['company_ids'] = [(6, 0, [company.id])]
        else:
            vals['company_id'] = company.id
        acc = Account.create(vals)
        created_accs.append((code, acc.id, name, atype))
        print('  [CREADA] %s -> id=%d %s (%s)' % (code, acc.id, acc.name, acc.account_type))

# 2. Verificar saldo actual en Odoo de la cuenta puente 6.0.0.00.030
puente = find_acc('6.0.0.00.030')
if not puente:
    raise SystemExit('ERROR: No se encontró la cuenta puente 6.0.0.00.030')
env.cr.execute("""
    SELECT COALESCE(SUM(l.balance), 0)
    FROM account_move_line l
    JOIN account_move m ON m.id = l.move_id
    WHERE m.company_id = %s AND m.state = 'posted' AND l.account_id = %s
""", (company.id, puente.id))
puente_actual = q2(env.cr.fetchone()[0])
print('\nSaldo actual 6.0.0.00.030 (posted): %s' % ('{:,.2f}'.format(puente_actual)))
if puente_actual != Decimal('-2448413713.71'):
    print('  !! AVISO: el saldo actual de 6.0.0.00.030 difiere del auditado (-2,448,413,713.71).')
    print('  !! Con la reversa fija quedará en: %s' % ('{:,.2f}'.format(puente_actual + Decimal('2448413713.71'))))

# 3. Preparar las 110 líneas del asiento
line_cmds = []
tot_d = Decimal('0')
tot_c = Decimal('0')

for code, label, sal_str in EXCEL_LINES + REVERSAL_LINES:
    acc = find_acc(code)
    if not acc:
        raise SystemExit('ERROR: No existe la cuenta %s (%s)' % (code, label))
    sal = q2(sal_str)
    if sal == 0:
        continue
    debit = sal if sal > 0 else Decimal('0.00')
    credit = -sal if sal < 0 else Decimal('0.00')
    tot_d += debit
    tot_c += credit
    line_cmds.append((0, 0, {
        'account_id': acc.id,
        'name': label,
        'debit': float(debit),
        'credit': float(credit),
    }))

print('\nLíneas preparadas: %d' % len(line_cmds))
print('Total Débitos    : %s' % ('{:,.2f}'.format(tot_d)))
print('Total Créditos   : %s' % ('{:,.2f}'.format(tot_c)))
print('Diferencia       : %s' % ('{:,.2f}'.format(tot_d - tot_c)))
if tot_d != tot_c:
    raise SystemExit('ERROR: El asiento no cuadra! Abortando.')

move = env['account.move'].with_company(company).create({
    'move_type': 'entry',
    'journal_id': journal.id,
    'date': MOVE_DATE,
    'ref': MOVE_REF,
    'line_ids': line_cmds,
})

print('\nAsiento creado (en estado %s): id=%d | name=%s | ref=%s | date=%s | líneas=%d' % (
    move.state, move.id, move.name, move.ref, move.date, len(move.line_ids)))
print('Cuentas creadas: %d -> %s' % (len(created_accs), created_accs))
print('Saldo proyectado 6.0.0.00.030 tras publicar: %s' % (
    '{:,.2f}'.format(puente_actual + Decimal('2448413713.71'))))

if DRY_RUN:
    env.cr.rollback()
    print('\n>>> DRY_RUN=True: SE HIZO ROLLBACK. No se guardó ningún cambio en la base.')
    print('>>> Para crear efectivamente las cuentas y el asiento en BORRADOR (draft), correr con DRY_RUN=0.')
else:
    env.cr.commit()
    print('\n>>> DRY_RUN=False: COMMIT OK. Las cuentas y el asiento quedaron guardados en estado DRAFT.')
    print('>>> Revisar en Contabilidad > Asientos contables (ref=%s) antes de Publicar.' % MOVE_REF)
__EOF_TRASPASO__
echo 'Instalado en ~/tmp/cargar_traspaso/crear_asiento_traspaso_1712.py'
md5sum ~/tmp/cargar_traspaso/crear_asiento_traspaso_1712.py

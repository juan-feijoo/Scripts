#!/bin/bash
# Pegar en el shell de Odoo.sh. Actualiza scripts/06_alinear_faa_122.py en ~/tmp/auditoria_completa
mkdir -p ~/tmp/auditoria_completa/scripts && cd ~/tmp/auditoria_completa
cat > ~/tmp/auditoria_completa/scripts/06_alinear_faa_122.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
import inspect
import os
from datetime import date

DRY_RUN = os.environ.get('DRY_RUN', '1') != '0'

h('06 - ALINEAR FA-A 00002-00000122 EN ODOO (DRY_RUN=%s)' % DRY_RUN)

Move = env['account.move']
comp = get_company()[0]

# Datos verificados en ARCA (FECompConsultar PdV=2, CbteTipo=1, CbteNro=122)
INV_ID = 44498
TARGET_NAME = 'FA-A 00002-00000122'
TARGET_DATE = date(2026, 10, 17)
TARGET_CAE = '86428190258990'
TARGET_CAE_DUE = date(2026, 10, 27)
EXPECTED_VAT = '27258840653'
EXPECTED_TOTAL = 42000.0

inv = Move.browse(INV_ID)
assert inv.exists(), 'No existe account.move id=%s' % INV_ID

print('Estado actual:')
print('  id=%s | name=%r | state=%s | date=%s | partner=%s (vat=%s)' % (
    inv.id, inv.name, inv.state, inv.invoice_date, inv.partner_id.name, inv.partner_id.vat))
print('  total=%.2f | CAE=%r | res=%r | origen=%s' % (
    inv.amount_total, inv.l10n_ar_afip_auth_code, inv.l10n_ar_afip_result, inv.invoice_origin))

assert inv.state == 'draft', 'La factura ya no está en draft (state=%s)' % inv.state
assert (inv.partner_id.vat or '').strip() == EXPECTED_VAT, 'CUIT inesperado: %r' % inv.partner_id.vat
assert abs(inv.amount_total - EXPECTED_TOTAL) < 0.01, 'Total inesperado: %.2f' % inv.amount_total
assert inv.journal_id.id == 23 and inv.l10n_latam_document_type_id.code == '1', 'Diario o DocType inesperado'

# Verificar que no exista otra factura con ese número en Odoo
dup = Move.search([
    ('journal_id', '=', 23),
    ('l10n_latam_document_type_id.code', '=', '1'),
    ('name', '=', TARGET_NAME),
    ('state', '=', 'posted'),
])
assert not dup, 'Ya existe en Odoo: %s' % dup.ids

# Localizar la clase de l10n_ar_edi que define _post para saltar solo el envío WSFE a ARCA
EdiCls = None
for cls in type(inv).__mro__:
    if '_post' in cls.__dict__:
        src = (inspect.getsourcefile(cls.__dict__['_post']) or '').replace('\\', '/')
        if '/l10n_ar_edi/' in src:
            EdiCls = cls
            break
assert EdiCls is not None, 'No se encontró l10n_ar_edi._post en el MRO'

CompanyCls = type(env['res.company'])
orig_get_conn = CompanyCls._l10n_ar_get_connection
orig_edi_post = EdiCls._post

def _blocked_conn(self, *args, **kwargs):
    raise RuntimeError('BLOQUEADO: action_post() intentó conectarse a ARCA')

def _skip_edi_post(self, soft=True):
    return super(EdiCls, self)._post(soft=soft)

CompanyCls._l10n_ar_get_connection = _blocked_conn
EdiCls._post = _skip_edi_post
try:
    vals = {
        'name': TARGET_NAME,
        'invoice_date': TARGET_DATE,
        'l10n_ar_afip_auth_code': TARGET_CAE,
        'l10n_ar_afip_auth_code_due': TARGET_CAE_DUE,
        'l10n_ar_afip_result': 'A',
    }
    inv.write(vals)
    inv.action_post()
finally:
    CompanyCls._l10n_ar_get_connection = orig_get_conn
    EdiCls._post = orig_edi_post

print('\nEstado luego de action_post():')
print('  id=%s | name=%r | state=%s | date=%s | seq_prefix=%r | seq_num=%s' % (
    inv.id, inv.name, inv.state, inv.invoice_date, inv.sequence_prefix, inv.sequence_number))
print('  CAE=%r | CAE_due=%s | res=%r | qr=%s' % (
    inv.l10n_ar_afip_auth_code, inv.l10n_ar_afip_auth_code_due, inv.l10n_ar_afip_result,
    'SI' if inv.l10n_ar_afip_qr_code else 'NO'))

assert inv.state == 'posted', 'No quedó posted'
assert inv.name == TARGET_NAME, 'Cambió el número a %r' % inv.name
assert inv.l10n_ar_afip_auth_code == TARGET_CAE, 'Cambió el CAE'

if DRY_RUN:
    env.cr.rollback()
    print('\n[DRY_RUN=1] Rollback ejecutado. No se guardaron cambios en la base.')
else:
    inv.message_post(
        body=(
            'Auditoría FB 2-3053 / FA-A 2-122: factura alineada con el comprobante ya autorizado en ARCA '
            '(17/10/2026, CAE %s, vto %s). Sin envío a ARCA.' % (TARGET_CAE, TARGET_CAE_DUE)
        ),
        message_type='comment',
        subtype_xmlid='mail.mt_note',
    )
    env.cr.commit()
    print('\n[DRY_RUN=0] COMMIT ejecutado. FA-A 00002-00000122 alineada en producción.')
__EOF_AUDIT__
echo 'Listo scripts/06_alinear_faa_122.py'

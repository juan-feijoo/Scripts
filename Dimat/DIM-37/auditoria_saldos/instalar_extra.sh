#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/auditoria_saldos
mkdir -p ~/tmp/auditoria_saldos/scripts && cd ~/tmp/auditoria_saldos
cat > ~/tmp/auditoria_saldos/scripts/04_cuentas_partners_y_puente.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 04 - Plan de cuentas completo, cuentas por defecto en partners y campos obligatorios res.partner
company = get_company()
h('04 - CUENTAS PUENTE, CUENTAS DE PARTNERS Y CAMPOS RES.PARTNER (%s)' % company.name)

sub('Plan de cuentas completo (account.account)')
accs = env['account.account'].with_company(company).search([], order='code')
for a in accs:
    if has_field('account.account', 'company_ids') and company not in a.company_ids:
        continue
    print('  [id=%-4s] %-14s %-48s type=%-20s rec=%s' % (
        a.id, a.code, (a.name or '')[:48], a.account_type, a.reconcile))

sub('Distribución de property_account_receivable_id / payable_id en res.partner')
Partner = env['res.partner'].with_company(company)
ps = Partner.search(['|', ('company_id', '=', False), ('company_id', '=', company.id)])
rec_dist = {}
pay_dist = {}
for p in ps:
    r = p.property_account_receivable_id
    rk = '%s %s (id=%s)' % (r.code, r.name, r.id) if r else 'False'
    rec_dist[rk] = rec_dist.get(rk, 0) + 1
    pa = p.property_account_payable_id
    pk = '%s %s (id=%s)' % (pa.code, pa.name, pa.id) if pa else 'False'
    pay_dist[pk] = pay_dist.get(pk, 0) + 1

print('  Receivable en partners:')
for k, v in sorted(rec_dist.items(), key=lambda x: -x[1]):
    print('    %4d -> %s' % (v, k))
print('  Payable en partners:')
for k, v in sorted(pay_dist.items(), key=lambda x: -x[1]):
    print('    %4d -> %s' % (v, k))

sub('Campos requeridos o custom en res.partner')
for fname, field in sorted(Partner._fields.items()):
    if field.required or fname.startswith(('x_studio_', 'l10n_ar_', 'qualification')):
        print('  %-40s type=%-12s required=%-5s default=%s' % (
            fname, field.type, field.required, bool(field.default)))

sub('Responsabilidades AFIP (l10n_ar.afip.responsibility.type)')
if 'l10n_ar.afip.responsibility.type' in env:
    for rt in env['l10n_ar.afip.responsibility.type'].search([]):
        print('  [id=%s] code=%s %s' % (rt.id, rt.code, rt.name))

sub('Prueba en memoria (new) de creación de partner mínimo con l10n_ar')
ar = env['res.country'].search([('code', '=', 'AR')], limit=1)
ri = env['l10n_ar.afip.responsibility.type'].search([('code', '=', '1')], limit=1) if 'l10n_ar.afip.responsibility.type' in env else False
vals = {'name': 'TEST PARTNER SALDOS', 'ref': 'TEST99', 'country_id': ar.id if ar else False}
if ri:
    vals['l10n_ar_afip_responsibility_type_id'] = ri.id
try:
    test_p = Partner.create(vals)
    print('  OK Partner.create sin VAT -> id=%s, rec=%s, pay=%s' % (
        test_p.id, test_p.property_account_receivable_id.code, test_p.property_account_payable_id.code))
except Exception as e:
    print('  FALLO Partner.create sin VAT: %s' % e)
finally:
    env.cr.rollback()
__EOF_AUDIT__
chmod +x ~/tmp/auditoria_saldos/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/auditoria_saldos:'; ls -R ~/tmp/auditoria_saldos | head -50

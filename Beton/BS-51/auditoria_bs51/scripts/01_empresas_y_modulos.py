# -*- coding: utf-8 -*-
# 01 - Compañías, configuración de Betón, módulos instalados y parámetros clave

h('01 - TODAS LAS COMPAÑÍAS (res.company)')
companies = env['res.company'].with_context(active_test=False).search([], order='id')
for c in companies:
    c_env = c.with_company(c)
    resp = fmt(c_env, 'l10n_ar_afip_responsibility_type_id') if has_field('res.company', 'l10n_ar_afip_responsibility_type_id') else 'N/A'
    chart = fmt(c_env, 'chart_template') if has_field('res.company', 'chart_template') else 'N/A'
    print('  [id=%s] %-30s active=%-5s currency=%-8s country=%-12s vat=%-15s chart=%-15s resp_iva=%s' % (
        c.id, c.name, c.active, c.currency_id.name, c.country_id.code, c.vat or False, chart, resp
    ))

company = get_company()
h('01B - DUMP COMPLETO DE COMPAÑÍA OBJETIVO: %s (id=%s)' % (company.name, company.id))
c_ctx = company.with_company(company)
dump(c_ctx, prefixes=[''])

if company.partner_id:
    sub('Partner de la compañía: %s (id=%s)' % (company.partner_id.display_name, company.partner_id.id))
    dump(company.partner_id, prefixes=['l10n_', 'property_account_'], names=[
        'name', 'vat', 'street', 'city', 'zip', 'state_id', 'country_id', 'email', 'phone', 'company_id',
    ])

h('01C - MÓDULOS INSTALADOS NO-ODOO O CUSTOM (/src/user/ o author != Odoo S.A.)')
mods = env['ir.module.module'].search([('state', '=', 'installed')], order='name')
custom_mods = mods.filtered(lambda m: 'Odoo S.A.' not in (m.author or ''))
print('Total instalados: %s | No-Odoo: %s' % (len(mods), len(custom_mods)))
for m in custom_mods:
    print('  %-40s v=%-18s author=%s' % (m.name, m.latest_version, m.author))

sub('Módulos core/l10n relevantes instalados')
prefixes_core = ('account', 'l10n_ar', 'l10n_latam', 'sale', 'purchase', 'stock', 'point_of_sale', 'mrp', 'crm', 'base_automation', 'web_studio')
for m in mods.filtered(lambda m: m.name.startswith(prefixes_core)):
    print('  %-40s v=%-18s' % (m.name, m.latest_version))

h('01D - PARÁMETROS DEL SISTEMA RELEVANTES (ir.config_parameter)')
params = env['ir.config_parameter'].search([], order='key')
skip_kw = ('secret', 'token', 'password', 'uuid', 'private', 'key', 'pass', 'salt')
keep_pref = ('account.', 'sale.', 'purchase.', 'stock.', 'point_of_sale.', 'l10n_ar.', 'base_setup.', 'product.')
for p in params:
    k_low = (p.key or '').lower()
    if any(sk in k_low for sk in skip_kw):
        continue
    if p.key.startswith(keep_pref):
        print('  %-55s = %s' % (p.key, (p.value or '')[:150]))

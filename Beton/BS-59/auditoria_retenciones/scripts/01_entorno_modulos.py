# -*- coding: utf-8 -*-
# 01 - Entorno, compañías y módulos de localización/retenciones/padrones instalados
import odoo

h('01 - ENTORNO Y COMPAÑÍAS')
print('Odoo release:', odoo.release.version, odoo.release.version_info)
print('DB:', env.cr.dbname)

companies = get_companies()
for c in companies:
    sub('Compañía: %s (id=%s)' % (c.name, c.id))
    dump(c, prefixes=['l10n_ar_', 'account_withholding'],
         names=['name', 'vat', 'country_id', 'state_id', 'currency_id',
                'account_fiscal_country_id', 'chart_template'])

h('01B - MÓDULOS INSTALADOS (l10n_ar / withholding / padron / adhoc / custom)')
mods = env['ir.module.module'].search([
    ('state', '=', 'installed'),
    '|', '|', '|', '|', '|',
    ('name', 'ilike', 'l10n_ar'),
    ('name', 'ilike', 'withholding'),
    ('name', 'ilike', 'padron'),
    ('name', 'ilike', 'retencion'),
    ('name', 'ilike', 'percepcion'),
    ('name', 'ilike', 'suss'),
], order='name')
for m in mods:
    print('  %-45s | %-15s | %s' % (m.name, m.installed_version or '', m.author or ''))

sub('Otros módulos instalados NO Odoo S.A.')
third_party = env['ir.module.module'].search([
    ('state', '=', 'installed'),
    ('author', 'not ilike', 'Odoo S.A.'),
], order='name')
for m in third_party:
    print('  %-45s | %-15s | %s' % (m.name, m.installed_version or '', m.author or ''))

sub('Módulos NO instalados pero disponibles (padron/jujuy/salta/withholding/l10n_ar)')
avail = env['ir.module.module'].search([
    ('state', '!=', 'installed'),
    '|', '|', '|', '|',
    ('name', 'ilike', 'padron'),
    ('name', 'ilike', 'jujuy'),
    ('name', 'ilike', 'salta'),
    ('name', 'ilike', 'withholding'),
    ('name', 'ilike', 'l10n_ar_ux'),
], order='name')
for m in avail:
    print('  %-45s | %-12s | %s' % (m.name, m.state, m.shortdesc or ''))

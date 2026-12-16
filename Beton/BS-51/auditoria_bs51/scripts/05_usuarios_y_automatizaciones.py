# -*- coding: utf-8 -*-
# 05 - Usuarios, grupos de permisos, reglas multi-compañía, automatizaciones y código custom

company = get_company()
h('05 - USUARIOS INTERNOS (res.users, share=False)')
users = env['res.users'].with_context(active_test=False).search([('share', '=', False)], order='id')
group_field = 'group_ids' if has_field('res.users', 'group_ids') else 'groups_id'
print('Total usuarios internos: %s (campo de grupos: %s)' % (len(users), group_field))

has_cat = has_field('res.groups', 'category_id')
has_priv = has_field('res.groups', 'privilege_id')

def grp_cat(g):
    if has_cat and g.category_id:
        return g.category_id.name or ''
    if has_priv and g.privilege_id:
        return g.privilege_id.name or ''
    return 'Extra'

for u in users:
    grps = u[group_field]
    cat_grps = []
    for g in grps.sorted(lambda x: (grp_cat(x), x.id)):
        cat = grp_cat(g)
        if any(k in cat.lower() for k in ('accounting', 'invoicing', 'contab', 'factur', 'sales', 'venta', 'purchase', 'compra', 'inventory', 'stock', 'point of sale', 'punto de venta', 'admin', 'ajustes')):
            cat_grps.append('%s: %s (id=%s)' % (cat, g.name, g.id))
    sub('[id=%s] login=%s | name=%s | active=%s' % (u.id, u.login, u.name, u.active))
    print('  company_id=%s | company_ids=%s' % (
        '%s (id=%s)' % (u.company_id.name, u.company_id.id) if u.company_id else False,
        [(c.id, c.name) for c in u.company_ids],
    ))
    print('  grupos clave (%s de %s totales):' % (len(cat_grps), len(grps)))
    for cg in cat_grps:
        print('    - %s' % cg)

h('05B - AUTOMATIZACIONES, ACCIONES DE SERVIDOR Y CRONS CUSTOM')
if 'base.automation' in env:
    sub('base.automation')
    for a in env['base.automation'].with_context(active_test=False).search([]):
        print('  [id=%s] active=%s model=%s trigger=%s name=%s' % (
            a.id, a.active, a.model_id.model, a.trigger, a.name
        ))

sub('ir.actions.server (state=code)')
for sa in env['ir.actions.server'].search([('state', '=', 'code')]):
    print('  [id=%s] model=%s name=%s' % (sa.id, sa.model_id.model, sa.name))
    if sa.code:
        print('    code: %s' % sa.code.replace('\n', ' | ')[:250])

sub('ir.cron activos/custom')
for cr in env['ir.cron'].with_context(active_test=False).search([]):
    if 'x_' in (cr.name or '').lower() or (cr.model_id.model in ('account.move', 'account.journal', 'res.company')):
        print('  [id=%s] active=%s model=%s interval=%s%s name=%s' % (
            cr.id, cr.active, cr.model_id.model, cr.interval_number, cr.interval_type, cr.name
        ))

h('05C - REGLAS DE REGISTRO (ir.rule) PERSONALIZADAS O SOBRE MODELOS CLAVE')
rules = env['ir.rule'].with_context(active_test=False).search([
    ('model_id.model', 'in', ['res.company', 'account.journal', 'account.move', 'account.payment', 'account.account', 'product.pricelist', 'sale.order', 'purchase.order', 'res.partner', 'product.template'])
], order='model_id, id')
for r in rules:
    print('  [id=%-4s] model=%-20s active=%-5s global=%-5s name=%s | dom=%s' % (
        r.id, r.model_id.model, r.active, r.global_flag if has_field('ir.rule', 'global_flag') else getattr(r, 'global', None),
        r.name, r.domain_force
    ))

h('05D - OVERRIDES CUSTOM EN /src/user/ (MRO)')
method_sources('res.company', ['create', 'write', '_get_chart_template_mapping'])
method_sources('account.journal', ['create', 'write', 'unlink'])
method_sources('account.move', ['_post', '_get_last_sequence', 'action_post'])
method_sources('account.payment', ['action_post', '_get_valid_payment_account_types'])
method_sources('sale.order', ['action_confirm', '_prepare_invoice'])

h('05E - GRUPOS DE SEGURIDAD RELEVANTES DISPONIBLES')
all_grps = env['res.groups'].search([], order='id')
ext_ids = safe(all_grps.get_external_id) or {}
for g in all_grps:
    cat = grp_cat(g)
    if any(k in cat.lower() for k in ('accounting', 'invoicing', 'contab', 'factur', 'sales', 'venta', 'purchase', 'compra', 'inventory', 'stock', 'point of sale', 'punto de venta', 'admin', 'ajustes')):
        xmlid = ext_ids.get(g.id, '')
        print('  [id=%-4s] %-25s | %-35s | %s' % (g.id, cat[:25], (g.name or '')[:35], xmlid))


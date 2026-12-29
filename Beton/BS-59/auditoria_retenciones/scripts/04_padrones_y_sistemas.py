# -*- coding: utf-8 -*-
# 04 - Padrones, escalas, crons, automatizaciones y código custom sobre retenciones/percepciones

h('04 - MODELOS RELACIONADOS CON PADRONES / RETENCIONES / ESCALAS / JUJUY / SALTA')
models = env['ir.model'].search([
    '|', '|', '|', '|', '|', '|',
    ('model', 'ilike', 'padron'),
    ('model', 'ilike', 'withholding'),
    ('model', 'ilike', 'aliquot'),
    ('model', 'ilike', 'scale'),
    ('model', 'ilike', 'jujuy'),
    ('model', 'ilike', 'salta'),
    ('model', 'ilike', 'suss'),
], order='model')
for m in models:
    cnt = '?'
    try:
        cnt = env[m.model].with_context(active_test=False).search_count([])
    except Exception:
        pass
    print('  %-50s | regs=%-8s | %s' % (m.model, cnt, m.name or ''))

h('04B - ESCALAS / TABLAS DE GANANCIAS (si existen)')
for mname in ('l10n_ar.earnings.scale.line', 'l10n_ar.tax.scale', 'account.tax.scale', 'l10n_ar.withholding.scale'):
    if mname in env:
        recs = env[mname].search([], limit=50)
        sub('%s (%s registros)' % (mname, env[mname].search_count([])))
        for r in recs:
            print('  id=%s | %s' % (r.id, r.display_name))

h('04C - CRONS RELACIONADOS (activos e inactivos)')
crons = env['ir.cron'].with_context(active_test=False).search([
    '|', '|', '|', '|',
    ('name', 'ilike', 'padron'),
    ('name', 'ilike', 'retenc'),
    ('name', 'ilike', 'percep'),
    ('name', 'ilike', 'withhold'),
    ('name', 'ilike', 'l10n_ar'),
], order='active desc, name')
for crn in crons:
    print('  [%s] id=%-4s | model=%-30s | %s' % (
        'ACT' if crn.active else 'ARC', crn.id, crn.model_id.model or '-', crn.name))

h('04D - AUTOMATIZACIONES Y ACCIONES DE SERVIDOR SOBRE account.tax / account.payment / res.partner')
autos = env['base.automation'].with_context(active_test=False).search([
    ('model_id.model', 'in', ['account.tax', 'account.payment', 'account.move', 'res.partner']),
])
for a in autos:
    print('  [%s] model=%-18s | trigger=%-20s | %s' % ('ACT' if a.active else 'ARC', a.model_id.model, a.trigger, a.name))

h('04E - OVERRIDES DE CÓDIGO CUSTOM SOBRE RETENCIONES')
safe(method_sources, 'account.tax', ['write', 'unlink', 'compute_all', '_l10n_ar_get_withholding_amount'], only_custom=True)
safe(method_sources, 'account.payment', ['action_post', '_compute_l10n_ar_withholding_ids', '_prepare_withholding_move_line_default_values'], only_custom=True)

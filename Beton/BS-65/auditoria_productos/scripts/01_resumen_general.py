# -*- coding: utf-8 -*-
from collections import Counter

h('01 - RESUMEN GENERAL DE PRODUCTOS Y ENTORNO (SOLO LECTURA)')

# 1. Compañías
sub('Compañías')
companies = env['res.company'].search([], order='id')
for c in companies:
    print('  id=%s | name=%r | currency=%s | country=%s' % (
        c.id, c.name, c.currency_id.name, c.country_id.code or '-'
    ))

# 2. Módulos relevantes
sub('Módulos relevantes instalados')
mod_names = ['product', 'stock', 'purchase', 'sale_management', 'mrp', 'uom', 'product_expiry', 'account']
mods = env['ir.module.module'].search([('name', 'in', mod_names)], order='name')
for m in mods:
    print('  %-20s state=%-12s version=%s' % (m.name, m.state, m.latest_version or '-'))

# 3. Conteos de product.template
sub('Conteos product.template')
PT = env['product.template']
n_act = PT.search_count([('active', '=', True)])
n_arch = PT.with_context(active_test=False).search_count([('active', '=', False)])
print('  Activos   : %s' % n_act)
print('  Archivados: %s (se obvian en el cruce)' % n_arch)

activos = PT.search([('active', '=', True)])
con_code = activos.filtered(lambda p: (p.default_code or '').strip())
sin_code = activos - con_code
print('  Activos CON default_code: %s' % len(con_code))
print('  Activos SIN default_code: %s' % len(sin_code))

# 4. Duplicados de default_code en activos
sub('default_code duplicados (exacto y strip/upper)')
cnt_exact = Counter((p.default_code or '') for p in con_code)
dup_exact = {k: v for k, v in cnt_exact.items() if v > 1}
print('  Duplicados exactos: %s' % len(dup_exact))
for k, v in sorted(dup_exact.items())[:50]:
    prods = con_code.filtered(lambda p: (p.default_code or '') == k)
    print('    %r (%sx): %s' % (k, v, [(p.id, p.name) for p in prods]))

cnt_norm = Counter((p.default_code or '').strip().upper() for p in con_code)
dup_norm = {k: v for k, v in cnt_norm.items() if v > 1}
print('  Duplicados normalizados (strip+upper): %s' % len(dup_norm))
for k, v in sorted(dup_norm.items())[:50]:
    if k not in dup_exact:
        prods = con_code.filtered(lambda p: (p.default_code or '').strip().upper() == k)
        print('    %r (%sx): %s' % (k, v, [(p.id, p.default_code, p.name) for p in prods]))

# 5. Compañía en productos activos
sub('Distribución por company_id (activos)')
cnt_comp = Counter(p.company_id.name if p.company_id else '<COMPARTIDO / False>' for p in activos)
for k, v in cnt_comp.most_common():
    print('  %-40s %s' % (k, v))

# 6. Tipos, almacenables, variantes, tracking, expiración
sub('Distribuciones clave (activos)')
for fname in ['type', 'is_storable', 'tracking', 'use_expiration_date', 'sale_ok', 'purchase_ok']:
    if has_field('product.template', fname):
        cnt = Counter(getattr(p, fname) for p in activos)
        print('  %-22s %s' % (fname, dict(cnt.most_common())))
    else:
        print('  %-22s <no existe en este Odoo>' % fname)

# 7. Variantes
PP = env['product.product']
n_pp_act = PP.search_count([('active', '=', True)])
multi_var = activos.filtered(lambda p: len(p.product_variant_ids) > 1)
print('  Variantes activas (product.product): %s' % n_pp_act)
print('  Templates con >1 variante          : %s' % len(multi_var))
for p in multi_var[:20]:
    print('    tmpl_id=%s | code=%r | name=%r | variants=%s' % (
        p.id, p.default_code, p.name, len(p.product_variant_ids)
    ))

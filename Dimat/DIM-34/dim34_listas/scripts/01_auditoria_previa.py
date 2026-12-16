# -*- coding: utf-8 -*-
# 01_auditoria_previa.py - Solo lectura. Audita monedas, listas existentes, match de default_code y categorías.
from collections import defaultdict

h('01 - AUDITORIA PREVIA DIM-34 (SOLO LECTURA)')

data = load_listas_data()
providers = data['providers']

sub('Version Odoo y Compañías')
print('Odoo release:', getattr(env, 'cr', None) and env['ir.module.module'].sudo().search([('name', '=', 'base')], limit=1).latest_version)
for comp in env['res.company'].search([]):
    print('  Company id=%s | %s | currency=%s' % (comp.id, comp.name, comp.currency_id.name))

sub('Monedas ARS y USD')
for cname in ('ARS', 'USD'):
    cur = env['res.currency'].with_context(active_test=False).search([('name', '=', cname)], limit=1)
    if cur:
        print('  %s: id=%s | active=%s | symbol=%s' % (cname, cur.id, cur.active, cur.symbol))
    else:
        print('  !! %s: NO ENCONTRADA' % cname)

sub('Listas de precios existentes (product.pricelist)')
pls = env['product.pricelist'].with_context(active_test=False).search([], order='id')
for pl in pls:
    cnt = env['product.pricelist.item'].search_count([('pricelist_id', '=', pl.id)])
    print('  id=%-4s | active=%-5s | %-4s | company=%-20s | items=%-5s | %s' % (
        pl.id, pl.active, pl.currency_id.name, pl.company_id.name or 'Global', cnt, pl.name
    ))

sub('Match de default_code contra product.product y auditoria de categorias')
all_skus = set()
for p in providers:
    for it in p['items']:
        all_skus.add(it['sku'])

products = env['product.product'].with_context(active_test=False).search([('default_code', 'in', list(all_skus))])
by_code = defaultdict(list)
for prod in products:
    by_code[prod.default_code].append(prod)

dup_in_odoo = {k: v for k, v in by_code.items() if len(v) > 1}
print('SKUs unicos en Excel: %s | Encontrados en Odoo (default_code exacto): %s | Duplicados en Odoo: %s' % (
    len(all_skus), len(by_code), len(dup_in_odoo)
))
if dup_in_odoo:
    print('  !! Ejemplos de default_code duplicados en Odoo (primeros 15):')
    for k, prods in list(dup_in_odoo.items())[:15]:
        print('     %s -> ids=%s' % (k, [(pr.id, pr.active, pr.display_name) for pr in prods]))

for p in providers:
    sheet = p['sheet']
    skus = {it['sku'] for it in p['items']}
    found_active = 0
    found_archived = 0
    missing = 0
    categs = defaultdict(int)
    for sku in skus:
        prods = by_code.get(sku, [])
        if not prods:
            missing += 1
        else:
            act = [pr for pr in prods if pr.active]
            if act:
                found_active += 1
                categs[act[0].categ_id.complete_name] += 1
            else:
                found_archived += 1
    top_cats = sorted(categs.items(), key=lambda x: -x[1])[:5]
    print('\n  [%s] (%s, recargo %.0f%%)' % (sheet, p['currency'], p['margin'] * 100))
    print('    SKUs unicos=%s | activos=%s | archivados=%s | no encontrados=%s' % (
        len(skus), found_active, found_archived, missing
    ))
    print('    Categorias distintas=%s | Top 5: %s' % (len(categs), top_cats))

env.cr.rollback()

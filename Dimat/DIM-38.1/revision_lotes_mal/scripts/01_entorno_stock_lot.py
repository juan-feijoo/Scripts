# -*- coding: utf-8 -*-
# 01 - Relevamiento de entorno, compañías, ubicaciones y estructura de stock.lot (SOLO LECTURA)
h('01 - ENTORNO Y ESTRUCTURA DE stock.lot (SOLO LECTURA)')

sub('Versión Odoo y Compañías')
try:
    import odoo.release
    print('  odoo.release.version:', odoo.release.version)
    print('  odoo.release.version_info:', odoo.release.version_info)
except Exception as e:
    print('  error version:', e)

for c in env['res.company'].search([]):
    print('  company id=%s name=%r' % (c.id, c.name))

sub('Módulos relevantes instalados (stock / expiry / custom)')
mods = env['ir.module.module'].search([('state', '=', 'installed')])
rel = mods.filtered(lambda m: any(k in m.name for k in ('stock', 'expir', 'lot', 'dimat', 'despach', 'partida'))
                    or (m.author and 'Odoo S.A.' not in m.author))
for m in sorted(rel, key=lambda x: x.name):
    print('  %-40s %-18s %s' % (m.name, m.installed_version or '', (m.author or '')[:40]))

sub('Campos en stock.lot relevantes (estándar + custom/studio)')
lot_model = env['stock.lot']
interesting = sorted(
    fn for fn in lot_model._fields
    if fn in ('name', 'ref', 'product_id', 'company_id', 'product_qty', 'note',
              'expiration_date', 'use_date', 'removal_date', 'alert_date', 'active',
              'create_date', 'write_date', 'create_uid', 'write_uid')
    or fn.startswith(('x_', 'l10n_'))
    or any(k in fn for k in ('despach', 'partid', 'lote', 'lot', 'ref', 'expir'))
)
for fn in interesting:
    f = lot_model._fields[fn]
    print('  %-35s type=%-12s string=%r' % (fn, f.type, f.string))

sub('Constraints SQL de stock_lot (PostgreSQL)')
env.cr.execute("""
    SELECT conname, pg_get_constraintdef(oid)
    FROM pg_constraint
    WHERE conrelid = 'stock_lot'::regclass
    ORDER BY conname
""")
for name, defn in env.cr.fetchall():
    print('  %-45s %s' % (name, defn))

sub('Índices únicos de stock_lot (PostgreSQL)')
env.cr.execute("""
    SELECT indexname, indexdef
    FROM pg_indexes
    WHERE tablename = 'stock_lot' AND indexdef ILIKE '%unique%'
    ORDER BY indexname
""")
for name, defn in env.cr.fetchall():
    print('  %-45s %s' % (name, defn))

sub('Ubicaciones internas y almacenes')
for wh in env['stock.warehouse'].search([]):
    print('  WH id=%s code=%r name=%r lot_stock=%s (company=%s)' % (
        wh.id, wh.code, wh.name, wh.lot_stock_id.complete_name, wh.company_id.name))
locs = env['stock.location'].search([('usage', '=', 'internal')])
print('  Total ubicaciones internas:', len(locs))
for loc in locs:
    print('    loc id=%s name=%r company=%s' % (loc.id, loc.complete_name, loc.company_id.name if loc.company_id else False))

sub('Overrides custom en stock.lot (create/write/name_search)')
method_sources('stock.lot', ['create', 'write', '_check_unique_lot', 'name_search'], only_custom=True)

sub('Conteo global stock.lot y tracking por producto')
print('  Total stock.lot:', env['stock.lot'].with_context(active_test=False).search_count([]))
print('  Total filas MAL_ROWS embebidas:', len(MAL_ROWS))
print('  Total artículos únicos en MAL_ROWS:', len({r['cod_arti'] for r in MAL_ROWS}))
env.cr.rollback()

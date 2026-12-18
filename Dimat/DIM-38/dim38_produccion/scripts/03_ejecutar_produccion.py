# -*- coding: utf-8 -*-
# 03 - Ejecución unificada de Producción (catálogo + lotes + stock inicial)
# Por defecto DRY_RUN=True (simula todo en transacción real y ejecuta ROLLBACK).
# Para grabar en BD: DRY_RUN=0 odoo-bin shell ... (o DRY_RUN=0 bash run_all.sh)
from collections import Counter
from datetime import datetime

company = get_company()
h('03 - EJECUCIÓN PRODUCCIÓN (%s) | DB=%s | DRY_RUN=%s' % (company.name, env.cr.dbname, DRY_RUN))

loc = resolve_target_location(company)
if not loc:
    raise ValueError('No se pudo resolver la ubicación destino.')

ds = load_dataset()
idx = build_product_index(company, loc=loc)
defs = resolve_creation_defaults(company)
sku_actions, stock_ops = build_execution_plan(ds, idx)

if any(a['action'] == 'ERROR_DUP_ODOO' for a in sku_actions):
    raise ValueError('Hay códigos duplicados activos en Odoo. Revisar script 02 antes de ejecutar.')

Tmpl = env['product.template'].with_context(active_test=False)
Prod = env['product.product'].with_context(active_test=False)
Lot = env['stock.lot']
Quant = env['stock.quant']

has_brand = has_field('product.template', 'product_brand_id')
Brand = env[Tmpl._fields['product_brand_id'].comodel_name] if has_brand else None
brand_cache = {}
if Brand:
    for b in Brand.search([]):
        brand_cache[b.name.strip().lower()] = b

has_exp_field = has_field('stock.lot', 'expiration_date')
has_use_exp = has_field('product.template', 'use_expiration_date')
has_ref_field = has_field('stock.lot', 'ref')

created_cnt = 0
unarchived_cnt = 0
tracking_changed_cnt = 0
storable_changed_cnt = 0
errors = 0

prod_by_code = {}

sub('Fase 1-3: Preparación de catálogo (%s)' % ('SIMULACIÓN DRY_RUN' if DRY_RUN else 'EJECUCIÓN REAL'))

for a in sku_actions:
    cod = a['cod_articu']
    prod = a['product']
    art = a['art']
    try:
        if a['need_create']:
            vals = {
                'name': a['descrip'] or cod,
                'default_code': cod,
                'type': 'consu' if has_field('product.template', 'is_storable') else 'product',
                'tracking': a['target_tracking'],
                'uom_id': defs['uom'].id,
                'uom_po_id': defs['uom'].id,
            }
            if has_field('product.template', 'is_storable'):
                vals['is_storable'] = True
            if defs['categ']:
                vals['categ_id'] = defs['categ'].id
            if has_use_exp and a['target_tracking'] == 'lot' and a['has_expiration']:
                vals['use_expiration_date'] = True

            iva_v = defs['sale_taxes'].get(art.get('iva_vta'))
            if iva_v:
                vals['taxes_id'] = [(6, 0, [iva_v.id])]
            iva_c = defs['purch_taxes'].get(art.get('iva_cmp'))
            if iva_c:
                vals['supplier_taxes_id'] = [(6, 0, [iva_c.id])]

            bar = (art.get('barcode') or '').strip()
            if bar and bar not in idx['used_barcodes']:
                vals['barcode'] = bar
                idx['used_barcodes'].add(bar)

            brand_name = (art.get('brand') or '').strip()
            if Brand and SET_BRAND and brand_name:
                b_rec = brand_cache.get(brand_name.lower())
                if not b_rec:
                    b_rec = Brand.create({'name': brand_name})
                    brand_cache[brand_name.lower()] = b_rec
                vals['product_brand_id'] = b_rec.id
            elif brand_name:
                vals['description_sale'] = brand_name

            tmpl = Tmpl.create(vals)
            prod = tmpl.product_variant_id
            created_cnt += 1
            if created_cnt <= 25:
                print('  [CREATED] cod=%-18r prod_id=%-6s trk=%-4s | %s' % (
                    cod, prod.id, tmpl.tracking, tmpl.name[:40]))
        else:
            tmpl = prod.product_tmpl_id
            if a['need_unarchive']:
                tmpl.write({'active': True})
                if not prod.active:
                    prod.write({'active': True})
                unarchived_cnt += 1
                print('  [UNARCHIVED] cod=%-18r prod_id=%-6s' % (cod, prod.id))

            upd = {}
            if a['need_storable']:
                if has_field('product.template', 'is_storable'):
                    upd['is_storable'] = True
                else:
                    upd['type'] = 'product'
                storable_changed_cnt += 1

            if a['need_tracking_none']:
                q_nonzero = Quant.search_count([('product_id', '=', prod.id), ('quantity', '!=', 0)])
                m_cnt = env['stock.move.line'].search_count([('product_id', '=', prod.id), ('state', '=', 'done')])
                if q_nonzero or m_cnt:
                    raise ValueError('No se puede quitar lote: tiene quants=%s o move_lines=%s' % (q_nonzero, m_cnt))
                upd['tracking'] = 'none'
                if has_use_exp and tmpl.use_expiration_date:
                    upd['use_expiration_date'] = False
                tracking_changed_cnt += 1

            if upd:
                tmpl.write(upd)

        prod_by_code[cod] = prod
    except Exception as exc:
        errors += 1
        print('  [!! ERROR CATÁLOGO] cod=%r: %s' % (cod, exc))

sub('Fase 4-5: Carga de stock inicial (%s operaciones)' % len(stock_ops))

lots_created = 0
lots_reused = 0
applied_sin_lote = 0
applied_con_lote = 0
unchanged_cnt = 0
skipped_zero_floor = 0

for op in stock_ops:
    if op['mode'] == 'FLOOR_TO_ZERO':
        skipped_zero_floor += 1
        continue

    cod = op['cod_articu']
    prod = prod_by_code.get(cod) or op.get('product')
    if not prod:
        errors += 1
        op['mode'] = 'ERROR'
        op['note'] = 'Producto no disponible tras fase catálogo'
        continue
    op['product'] = prod

    try:
        lot = None
        if op['mode'] == 'CON_LOTE':
            lot_name = op['partida']
            lot = Lot.search([
                ('product_id', '=', prod.id),
                ('name', '=', lot_name),
                ('company_id', 'in', [company.id, False]),
            ], limit=1)
            exp_dt = to_exp_datetime_str(op['vencimiento'])
            if not lot:
                lot_vals = {'name': lot_name, 'product_id': prod.id, 'company_id': company.id}
                if has_ref_field and SET_LOT_REF and op['despacho'] and op['despacho'] != '.':
                    lot_vals['ref'] = op['despacho']
                if has_exp_field and exp_dt:
                    lot_vals['expiration_date'] = exp_dt
                lot = Lot.create(lot_vals)
                lots_created += 1
            else:
                lots_reused += 1

        target_qty = float(op['qty'])
        domain = [
            ('product_id', '=', prod.id),
            ('location_id', '=', loc.id),
            ('lot_id', '=', lot.id if lot else False),
            ('package_id', '=', False),
            ('owner_id', '=', False),
        ]
        quants = Quant.search(domain)
        if len(quants) > 1:
            raise ValueError('Múltiples quants para prod=%s lot=%s' % (prod.id, lot.id if lot else False))

        quant = quants[0] if quants else None
        cur_qty = quant.quantity if quant else 0.0
        if abs(cur_qty - target_qty) < 1e-6:
            unchanged_cnt += 1
            continue

        q_vals = {'inventory_quantity': target_qty}
        if has_field('stock.quant', 'inventory_quantity_set'):
            q_vals['inventory_quantity_set'] = True
        if ACCOUNTING_DATE and has_field('stock.quant', 'accounting_date'):
            q_vals['accounting_date'] = ACCOUNTING_DATE

        if quant:
            quant.write(q_vals)
        else:
            q_vals.update({'product_id': prod.id, 'location_id': loc.id})
            if lot:
                q_vals['lot_id'] = lot.id
            quant = Quant.with_context(inventory_mode=True).create(q_vals)

        ctx = {'inventory_name': INVENTORY_NAME}
        if ACCOUNTING_DATE:
            ctx['force_period_date'] = ACCOUNTING_DATE
        quant.with_context(**ctx).action_apply_inventory()

        if abs(quant.quantity - target_qty) > 1e-4:
            raise ValueError('Post-apply qty=%s != expected=%s' % (quant.quantity, target_qty))

        if lot:
            applied_con_lote += 1
        else:
            applied_sin_lote += 1
    except Exception as exc:
        errors += 1
        op['mode'] = 'ERROR'
        op['note'] = str(exc)
        print('  [!! ERROR STOCK] cod=%r part=%r: %s' % (cod, op['partida'], exc))

sub('Resumen final')
print('  Productos creados           :', created_cnt)
print('  Productos desarchivados     :', unarchived_cnt)
print('  Tracking pasado a none      :', tracking_changed_cnt)
print('  Marcados almacenables       :', storable_changed_cnt)
print('  Lotes creados / reutilizados:', lots_created, '/', lots_reused)
print('  Quants aplicados SIN LOTE   :', applied_sin_lote)
print('  Quants aplicados CON LOTE   :', applied_con_lote)
print('  Sin cambios                 :', unchanged_cnt)
print('  Omitidos por floor -> 0     :', skipped_zero_floor)
print('  Errores                     :', errors)

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
mode_tag = 'dryrun' if DRY_RUN else 'real'
csv_path = write_plan_csv('resultado_produccion_%s_%s.csv' % (mode_tag, ts), stock_ops)
print('  Reporte CSV                 :', csv_path)

if DRY_RUN:
    env.cr.rollback()
    print('\n>>> DRY_RUN=True: ROLLBACK ejecutado. La base NO fue modificada.')
elif errors > 0 and not ALLOW_PARTIAL:
    env.cr.rollback()
    print('\n>>> HUBO %s ERRORES y ALLOW_PARTIAL=0: ROLLBACK ejecutado. No se guardó nada.' % errors)
else:
    env.cr.commit()
    print('\n>>> DRY_RUN=False: COMMIT ejecutado exitosamente en %s.' % env.cr.dbname)

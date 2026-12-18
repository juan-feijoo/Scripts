# -*- coding: utf-8 -*-
# 03 - Importación de Stock por Lote/Partida vía stock.lot + stock.quant.action_apply_inventory()
# Por defecto DRY_RUN=True (simula todo en transacción real y ejecuta ROLLBACK).
# Para grabar en BD: DRY_RUN=0 odoo-bin shell ... (o DRY_RUN=0 bash run_all.sh)
from collections import Counter
from datetime import datetime

company = get_company()
h('03 - IMPORTACIÓN DE STOCK POR LOTES (%s) | DRY_RUN=%s' % (company.name, DRY_RUN))

loc = resolve_target_location(company)
if not loc:
    raise ValueError('No se pudo resolver la ubicación destino. Abortando.')

rows, meta = load_lot_rows()
idx = build_product_and_lot_index(company, loc=loc)
items = classify_lot_rows(rows, idx, loc=loc)

counts = Counter(it['status'] for it in items)
ok_items = [it for it in items if it['status'] == 'IMPORT_OK']

print('Archivo           :', meta.get('source_file'))
print('Ubicación destino :', '%s (id=%s)' % (loc.complete_name, loc.id))
print('SET_LOT_REF       :', SET_LOT_REF)
print('A procesar (OK)   :', len(ok_items))
print('Omitidos por regla:', {k: counts[k] for k in counts if k != 'IMPORT_OK'})

Lot = env['stock.lot']
Quant = env['stock.quant']
has_exp_field = has_field('stock.lot', 'expiration_date')
has_ref_field = has_field('stock.lot', 'ref')

lots_created = 0
lots_reused = 0
applied = 0
unchanged = 0
errors = 0

sub('Ejecutando creación de lotes y ajustes (%s)' % ('SIMULACIÓN DRY_RUN' if DRY_RUN else 'EJECUCIÓN REAL'))

for it in ok_items:
    prod = it['product']
    lot_name = it['partida']
    target_qty = float(it['saldo'])
    exp_dt = to_exp_datetime_str(it['vencimiento'])

    try:
        lot = Lot.search([
            ('product_id', '=', prod.id),
            ('name', '=', lot_name),
            ('company_id', 'in', [company.id, False]),
        ], limit=1)

        if not lot:
            lot_vals = {
                'name': lot_name,
                'product_id': prod.id,
                'company_id': company.id,
            }
            if has_ref_field and SET_LOT_REF and it['despacho'] and it['despacho'] != '.':
                lot_vals['ref'] = it['despacho']
            if has_exp_field and exp_dt:
                lot_vals['expiration_date'] = exp_dt
            lot = Lot.create(lot_vals)
            lots_created += 1
        else:
            lots_reused += 1
            upd = {}
            if has_exp_field and exp_dt and (UPDATE_EXISTING_LOT_EXP or not lot.expiration_date):
                upd['expiration_date'] = exp_dt
            if has_ref_field and SET_LOT_REF and it['despacho'] and it['despacho'] != '.' and not lot.ref:
                upd['ref'] = it['despacho']
            if upd:
                lot.write(upd)

        it['lot'] = lot

        quants = Quant.search([
            ('product_id', '=', prod.id),
            ('location_id', '=', loc.id),
            ('lot_id', '=', lot.id),
            ('package_id', '=', False),
            ('owner_id', '=', False),
        ])
        if len(quants) > 1:
            raise ValueError('Múltiples quants para prod=%s lot=%s en loc=%s: %s' % (
                prod.id, lot.id, loc.id, quants.ids))

        quant = quants[0] if quants else None
        cur_qty = quant.quantity if quant else 0.0
        if abs(cur_qty - target_qty) < 1e-6:
            unchanged += 1
            it['note'] = (it['note'] + '; ' if it['note'] else '') + 'sin cambios (ya tenía %s)' % cur_qty
            continue

        q_vals = {'inventory_quantity': target_qty}
        if has_field('stock.quant', 'inventory_quantity_set'):
            q_vals['inventory_quantity_set'] = True
        if ACCOUNTING_DATE and has_field('stock.quant', 'accounting_date'):
            q_vals['accounting_date'] = ACCOUNTING_DATE

        if quant:
            quant.write(q_vals)
        else:
            q_vals.update({'product_id': prod.id, 'location_id': loc.id, 'lot_id': lot.id})
            quant = Quant.with_context(inventory_mode=True).create(q_vals)

        ctx = {'inventory_name': INVENTORY_NAME}
        if ACCOUNTING_DATE:
            ctx['force_period_date'] = ACCOUNTING_DATE
        quant.with_context(**ctx).action_apply_inventory()

        if abs(quant.quantity - target_qty) > 1e-4:
            raise ValueError('Post-apply qty=%s != expected=%s' % (quant.quantity, target_qty))

        applied += 1
        if applied <= 25:
            print('  [APPLIED] cod=%-16r lot=%-12r (id=%s) venc=%-10s %s -> %s' % (
                it['cod_articu'], lot_name, lot.id, it['vencimiento'] or '-', cur_qty, target_qty))
    except Exception as exc:
        errors += 1
        it['status'] = 'ERROR'
        it['note'] = str(exc)
        print('  [!! ERROR] fila=%s cod=%r lot=%r: %s' % (
            it['row'], it['cod_articu'], lot_name, exc))

sub('Resumen final')
print('  Lotes creados      :', lots_created)
print('  Lotes reutilizados :', lots_reused)
print('  Quants aplicados   :', applied)
print('  Sin cambios        :', unchanged)
print('  Errores            :', errors)

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
mode_tag = 'dryrun' if DRY_RUN else 'real'
csv_path = write_lot_csv('resultado_lotes_%s_%s.csv' % (mode_tag, ts), items)
print('  Reporte CSV        :', csv_path)

if DRY_RUN:
    env.cr.rollback()
    print('\n>>> DRY_RUN=True: ROLLBACK ejecutado. La base NO fue modificada.')
elif errors > 0 and not ALLOW_PARTIAL:
    env.cr.rollback()
    print('\n>>> HUBO %s ERRORES y ALLOW_PARTIAL=0: ROLLBACK ejecutado. No se guardó nada.' % errors)
else:
    env.cr.commit()
    print('\n>>> DRY_RUN=False: COMMIT ejecutado exitosamente (%s lotes aplicados).' % applied)

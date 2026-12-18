# -*- coding: utf-8 -*-
# 03 - Importación de Stock Inicial vía stock.quant + action_apply_inventory()
# Por defecto DRY_RUN=True (simula todo en transacción real y ejecuta ROLLBACK).
# Para grabar en BD: DRY_RUN=0 odoo-bin shell ... (o DRY_RUN=0 bash run_all.sh)
from collections import Counter
from datetime import datetime

company = get_company()
h('03 - IMPORTACIÓN DE STOCK INICIAL (%s) | DRY_RUN=%s' % (company.name, DRY_RUN))

loc = resolve_target_location(company)
if not loc:
    raise ValueError('No se pudo resolver la ubicación destino. Abortando.')

rows, meta = load_stock_rows()
prod_index = build_product_index()
items, untouched_prods = classify_stock_rows(rows, prod_index, loc=loc)

counts = Counter(it['status'] for it in items)
import_ok = [it for it in items if it['status'] == 'IMPORT_OK']

print('Archivo           :', meta.get('source_file'))
print('Ubicación destino :', '%s (id=%s)' % (loc.complete_name, loc.id))
print('Fecha contable    :', ACCOUNTING_DATE or '(default de Odoo)')
print('A procesar (OK)   :', len(import_ok))
print('Omitidos por regla:', {k: counts[k] for k in counts if k != 'IMPORT_OK'})
print('Quants no tocados :', len(untouched_prods))

Quant = env['stock.quant']
applied = 0
unchanged = 0
errors = 0

sub('Ejecutando ajustes de inventario (%s)' % ('SIMULACIÓN DRY_RUN' if DRY_RUN else 'EJECUCIÓN REAL'))

for it in import_ok:
    prod = it['product']
    target_qty = float(it['saldo'])

    def _apply_one():
        quants = Quant.search([
            ('product_id', '=', prod.id),
            ('location_id', '=', loc.id),
            ('lot_id', '=', False),
            ('package_id', '=', False),
            ('owner_id', '=', False),
        ])
        if len(quants) > 1:
            raise ValueError('Múltiples quants sin lote para prod=%s en loc=%s: %s' % (
                prod.id, loc.id, quants.ids))

        quant = quants[0] if quants else None
        cur_qty = quant.quantity if quant else 0.0
        if abs(cur_qty - target_qty) < 1e-6:
            return 'UNCHANGED', cur_qty

        vals = {'inventory_quantity': target_qty}
        if has_field('stock.quant', 'inventory_quantity_set'):
            vals['inventory_quantity_set'] = True
        if ACCOUNTING_DATE and has_field('stock.quant', 'accounting_date'):
            vals['accounting_date'] = ACCOUNTING_DATE

        if quant:
            quant.write(vals)
        else:
            vals.update({'product_id': prod.id, 'location_id': loc.id})
            quant = Quant.with_context(inventory_mode=True).create(vals)

        ctx = {'inventory_name': INVENTORY_NAME}
        if ACCOUNTING_DATE:
            ctx['force_period_date'] = ACCOUNTING_DATE
        quant.with_context(**ctx).action_apply_inventory()

        if abs(quant.quantity - target_qty) > 1e-4:
            raise ValueError('Post-apply qty=%s != expected=%s' % (quant.quantity, target_qty))
        return 'APPLIED', cur_qty

    try:
        res_state, prev_qty = _apply_one()
        if res_state == 'UNCHANGED':
            unchanged += 1
            it['note'] = (it['note'] + '; ' if it['note'] else '') + 'sin cambios (ya tenía %s)' % prev_qty
        else:
            applied += 1
            if applied <= 25:
                print('  [APPLIED] cod=%-18r prod_id=%-6s %s -> %s' % (
                    it['cod_articu'], prod.id, prev_qty, target_qty))
    except Exception as exc:
        errors += 1
        it['status'] = 'ERROR'
        it['note'] = str(exc)
        print('  [!! ERROR] fila=%s cod=%r prod_id=%s: %s' % (
            it['row'], it['cod_articu'], prod.id, exc))

sub('Resumen final')
print('  Aplicados  :', applied)
print('  Sin cambios:', unchanged)
print('  Errores    :', errors)

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
mode_tag = 'dryrun' if DRY_RUN else 'real'
csv_path = write_audit_csv('resultado_importacion_%s_%s.csv' % (mode_tag, ts), items)
print('  Reporte CSV:', csv_path)

if DRY_RUN:
    env.cr.rollback()
    print('\n>>> DRY_RUN=True: ROLLBACK ejecutado. La base NO fue modificada.')
elif errors > 0 and not ALLOW_PARTIAL:
    env.cr.rollback()
    print('\n>>> HUBO %s ERRORES y ALLOW_PARTIAL=0: ROLLBACK ejecutado. No se guardó nada.' % errors)
else:
    env.cr.commit()
    print('\n>>> DRY_RUN=False: COMMIT ejecutado exitosamente (%s productos actualizados).' % applied)

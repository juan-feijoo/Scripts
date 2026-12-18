# -*- coding: utf-8 -*-
# 02 - Auditoría completa del plan de Producción (solo lectura)
from collections import Counter
from datetime import datetime

company = get_company()
h('02 - AUDITORÍA DE PLAN PRODUCCIÓN (%s)' % company.name)

loc = resolve_target_location(company)
ds = load_dataset()
idx = build_product_index(company, loc=loc)
sku_actions, stock_ops = build_execution_plan(ds, idx)

print('Ubicación destino :', ('%s (id=%s)' % (loc.complete_name, loc.id)) if loc else 'NO RESUELTA')
print('Total SKUs plan   :', len(sku_actions))

act_counts = Counter(a['action'] for a in sku_actions)
sub('Acciones sobre catálogo de productos')
for k, v in sorted(act_counts.items()):
    print('  %-35s : %s' % (k, v))

op_counts = Counter(op['mode'] for op in stock_ops)
sub('Operaciones de stock planificadas (%s líneas)' % len(stock_ops))
for k, v in sorted(op_counts.items()):
    qty_sum = sum(op['qty'] for op in stock_ops if op['mode'] == k)
    print('  %-20s : %s líneas | sum_qty=%.2f' % (k, v, qty_sum))

to_create = [a for a in sku_actions if a.get('need_create')]
sub('Productos a CREAR (%s)' % len(to_create))
for a in to_create:
    art = a['art']
    print('  cod=%-18r trk=%-4s ivaV=%s ivaC=%s marca=%-12r | %s' % (
        a['cod_articu'], a['target_tracking'], art.get('iva_vta'), art.get('iva_cmp'),
        art.get('brand', '')[:12], a['descrip'][:45]))

to_unarch = [a for a in sku_actions if a.get('need_unarchive')]
sub('Productos a DESARCHIVAR (%s)' % len(to_unarch))
for a in to_unarch:
    p = a['product']
    print('  cod=%-18r prod_id=%-6s trk_actual=%-4s -> %s | %s' % (
        a['cod_articu'], p.id, p.tracking, a['target_tracking'], a['descrip'][:45]))

to_none = [a for a in sku_actions if a.get('need_tracking_none')]
sub('Productos a QUITAR LOTE (tracking -> none) (%s)' % len(to_none))
for a in to_none:
    p = a['product']
    print('  cod=%-18r prod_id=%-6s motivo=%-14s (%s -> none) | %s' % (
        a['cod_articu'], p.id, a['reason'], p.tracking, a['descrip'][:40]))

floored = [op for op in stock_ops if op['raw_qty'] != op['qty']]
sub('Cantidades redondeadas hacia abajo (math.floor) (%s)' % len(floored))
for op in floored:
    print('  cod=%-18r part=%-10r %s -> %s | %s' % (
        op['cod_articu'], op['partida'], op['raw_qty'], op['qty'], op['mode']))

errors_dup = [a for a in sku_actions if a['action'] == 'ERROR_DUP_ODOO']
if errors_dup:
    sub('!! DUPLICADOS EN ODOO (%s)' % len(errors_dup))
    for a in errors_dup:
        print('  cod=%r -> %s' % (a['cod_articu'], a['reason']))

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
csv_path = write_plan_csv('plan_produccion_audit_%s.csv' % ts, stock_ops)
print('\nCSV del plan guardado en:', csv_path)

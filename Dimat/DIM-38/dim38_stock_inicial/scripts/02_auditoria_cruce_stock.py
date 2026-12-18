# -*- coding: utf-8 -*-
# 02 - Auditoría de cruce entre el archivo de saldos y Odoo (solo lectura).
from collections import Counter
from datetime import datetime

company = get_company()
h('02 - AUDITORÍA DE CRUCE ARCHIVO vs ODOO (%s)' % company.name)

rows, meta = load_stock_rows()
loc = resolve_target_location(company)
print('Archivo fuente     :', meta.get('source_file'))
print('Ubicación destino  :', ('%s (id=%s)' % (loc.complete_name, loc.id)) if loc else 'NO RESUELTA')
print('Reglas activas     : SKIP_LOT_TRACKED=%s | SKIP_DECIMALS=%s | SKIP_ZERO=%s | SKIP_NEGATIVES=%s' % (
    SKIP_LOT_TRACKED, SKIP_DECIMALS, SKIP_ZERO, SKIP_NEGATIVES))

prod_index = build_product_index()
items, untouched_prods = classify_stock_rows(rows, prod_index, loc=loc)

counts = Counter(it['status'] for it in items)
sub('Resumen de clasificación (%s filas)' % len(items))
for st in ('IMPORT_OK', 'SKIP_ZERO', 'SKIP_NEGATIVE', 'SKIP_TRACKING', 'SKIP_DECIMAL',
           'NOT_FOUND', 'ARCHIVED', 'NOT_STORABLE', 'DUP_IN_ODOO', 'DUP_IN_FILE'):
    print('  %-18s : %s' % (st, counts.get(st, 0)))

import_ok = [it for it in items if it['status'] == 'IMPORT_OK']
print('\n  Total unidades a cargar (IMPORT_OK): %.4f' % sum(it['saldo'] for it in import_ok))
print('  Productos en ubicación destino NO presentes en archivo (quants de prueba intactos): %s' % len(untouched_prods))

def _print_group(title, status_list, limit=200, filter_fn=None):
    grp = [it for it in items if it['status'] in status_list and (not filter_fn or filter_fn(it))]
    sub('%s (%s casos)' % (title, len(grp)))
    for it in grp[:limit]:
        p = it.get('product')
        p_info = ('id=%s tracking=%s uom=%s cur_qty=%s' % (
            p.id, p.tracking, p.uom_id.name, it['current_qty'])) if p else '-'
        print('  fila=%-4s cod=%-20r saldo=%-10s | %s | %s | %s' % (
            it['row'], it['cod_articu'], it['saldo'], it['descrip'][:35], p_info, it['note']))
    if len(grp) > limit:
        print('  ... (%s más, ver CSV de auditoría)' % (len(grp) - limit))

_print_group('Excluidos por Lote/Serie en Odoo (SKIP_TRACKING)', ['SKIP_TRACKING'], limit=100)
_print_group('Excluidos por Decimales (SKIP_DECIMAL)', ['SKIP_DECIMAL'], limit=100)
_print_group('No encontrados con SALDO > 0 - POSIBLES NUEVOS (CRÍTICO)', ['NOT_FOUND'], limit=1000, filter_fn=lambda x: x['saldo'] > 0)
_print_group('No encontrados con SALDO <= 0', ['NOT_FOUND'], limit=30, filter_fn=lambda x: x['saldo'] <= 0)
_print_group('Archivados en Odoo con SALDO > 0 - CONSULTAR DESARCHIVAR', ['ARCHIVED'], limit=1000, filter_fn=lambda x: x['saldo'] > 0)
_print_group('No almacenables / Duplicados', ['NOT_STORABLE', 'DUP_IN_ODOO', 'DUP_IN_FILE'], limit=100)
_print_group('Saldos Negativos en archivo (NO se importan)', ['SKIP_NEGATIVE'], limit=100)
_print_group('Saldos 0 en archivo que tienen stock previo en Staging', ['SKIP_ZERO'], limit=100,
             filter_fn=lambda x: x['current_qty'] and abs(x['current_qty']) > 1e-6)
_print_group('IMPORT_OK con alertas (reservas / lotes previos / espacios)', ['IMPORT_OK'], limit=100,
             filter_fn=lambda x: bool(x['note']))

sub('Muestra primeros 25 IMPORT_OK')
for it in import_ok[:25]:
    p = it['product']
    print('  fila=%-4s cod=%-18r -> prod_id=%-6s cur=%-8s -> new=%-8s (%s)' % (
        it['row'], it['cod_articu'], p.id, it['current_qty'], it['saldo'], p.name[:40]))

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
csv_path = write_audit_csv('auditoria_cruce_%s.csv' % ts, items)
pend_items = [it for it in items if it['saldo'] > 0 and it['status'] in (
    'NOT_FOUND', 'ARCHIVED', 'SKIP_DECIMAL', 'NOT_STORABLE', 'DUP_IN_ODOO', 'DUP_IN_FILE')]
pend_path = write_audit_csv('pendientes_cliente_%s.csv' % ts, pend_items)
print('\nCSV de auditoría completo guardado en:', csv_path)
print('CSV de pendientes cliente (sin lotes) :', pend_path, '(%s filas)' % len(pend_items))

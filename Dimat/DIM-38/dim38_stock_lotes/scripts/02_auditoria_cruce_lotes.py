# -*- coding: utf-8 -*-
# 02 - Auditoría de cruce de Por partida (4).xlsx contra Odoo (solo lectura)
from collections import Counter
from datetime import datetime

company = get_company()
h('02 - AUDITORÍA DE CRUCE POR PARTIDA vs ODOO (%s)' % company.name)

rows, meta = load_lot_rows()
loc = resolve_target_location(company)
print('Archivo fuente   :', meta.get('source_file'))
print('Ubicación        :', ('%s (id=%s)' % (loc.complete_name, loc.id)) if loc else 'NO RESUELTA')
print('Reglas activas   : SKIP_NO_TRACKING=%s | SKIP_DECIMALS=%s | SKIP_DOT_LOT=%s' % (
    SKIP_NO_TRACKING, SKIP_DECIMALS, SKIP_DOT_LOT))

idx = build_product_and_lot_index(company, loc=loc)
items = classify_lot_rows(rows, idx, loc=loc)

counts = Counter(it['status'] for it in items)
sub('Resumen de clasificación (%s filas)' % len(items))
for st in ('IMPORT_OK', 'SKIP_NO_TRACKING', 'SKIP_DECIMAL', 'SKIP_DOT_LOT', 'SERIAL_QTY_GT_1',
           'NOT_FOUND', 'ARCHIVED', 'NOT_STORABLE', 'DUP_IN_ODOO', 'DUP_IN_FILE', 'SKIP_ZERO', 'SKIP_NEGATIVE'):
    if counts.get(st, 0) or st in ('IMPORT_OK', 'SKIP_NO_TRACKING', 'SKIP_DECIMAL', 'NOT_FOUND', 'ARCHIVED'):
        print('  %-20s : %s' % (st, counts.get(st, 0)))

ok_items = [it for it in items if it['status'] == 'IMPORT_OK']
print('\n  Total unidades a cargar (IMPORT_OK): %.4f' % sum(it['saldo'] for it in ok_items))
print('  SKUs únicos en IMPORT_OK           : %s' % len(set(it['cod_articu'] for it in ok_items)))


def _print_group(title, statuses, limit=300):
    grp = [it for it in items if it['status'] in statuses]
    sub('%s (%s casos)' % (title, len(grp)))
    for it in grp[:limit]:
        p = it.get('product')
        p_txt = ('id=%s trk=%s' % (p.id, p.tracking)) if p else '-'
        print('  fila=%-4s cod=%-18r part=%-14r venc=%-10s qty=%-8s | %s | %s' % (
            it['row'], it['cod_articu'], it['partida'], it['vencimiento'] or '-',
            it['saldo'], p_txt, it['note']))
    if len(grp) > limit:
        print('  ... (%s más, ver CSV)' % (len(grp) - limit))


_print_group('Omitidos porque en Odoo tracking=none (van en Saldos sin lote)', ['SKIP_NO_TRACKING'], limit=200)
_print_group('Excluidos por Decimales (SKIP_DECIMAL)', ['SKIP_DECIMAL'], limit=100)
_print_group('Excluidos por Partida "." o vacía (SKIP_DOT_LOT)', ['SKIP_DOT_LOT'], limit=100)
_print_group('Error Serie con qty != 1 (SERIAL_QTY_GT_1)', ['SERIAL_QTY_GT_1'], limit=100)
_print_group('No encontrados en Odoo (NOT_FOUND)', ['NOT_FOUND'], limit=500)
_print_group('Archivados en Odoo (ARCHIVED)', ['ARCHIVED'], limit=500)
_print_group('No almacenables / Duplicados', ['NOT_STORABLE', 'DUP_IN_ODOO', 'DUP_IN_FILE'], limit=100)

alerts = [it for it in ok_items if it['note']]
sub('IMPORT_OK con alertas / notas (%s casos)' % len(alerts))
for it in alerts[:100]:
    print('  fila=%-4s cod=%-18r part=%-14r venc=%-10s qty=%-8s | %s' % (
        it['row'], it['cod_articu'], it['partida'], it['vencimiento'] or '-', it['saldo'], it['note']))

sub('Muestra primeros 25 IMPORT_OK')
for it in ok_items[:25]:
    print('  fila=%-4s cod=%-18r part=%-14r venc=%-10s cur=%-6s -> new=%-8s' % (
        it['row'], it['cod_articu'], it['partida'], it['vencimiento'] or '-',
        it['current_qty'], it['saldo']))

ts = datetime.now().strftime('%Y%m%d_%H%M%S')
csv_path = write_lot_csv('auditoria_lotes_%s.csv' % ts, items)
print('\nCSV completo guardado en:', csv_path)

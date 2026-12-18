# -*- coding: utf-8 -*-
"""Empaqueta los 3 archivos finales de ../Stock/ (Saldos de stock.xls, Saldos de Partidas.xls, Artículos.xlsx)
en prod_stock_dataset.json y scripts/00_cargar_dataset.py."""
import base64
import datetime as dt
import json
import os
import sys
import zlib
from collections import Counter

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
STOCK_DIR = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.abspath(os.path.join(BASE_DIR, '..', 'Stock'))
JSON_OUT = os.path.join(BASE_DIR, 'prod_stock_dataset.json')
LOADER_OUT = os.path.join(BASE_DIR, 'scripts', '00_cargar_dataset.py')


def _fmt_xls_date(wb, val, ctype):
    import xlrd
    if val in (None, ''):
        return None
    if ctype == xlrd.XL_CELL_DATE:
        return xlrd.xldate_as_datetime(val, wb.datemode).date().isoformat()
    if isinstance(val, (int, float)) and val > 20000:
        return xlrd.xldate_as_datetime(val, wb.datemode).date().isoformat()
    if isinstance(val, dt.datetime):
        return val.date().isoformat()
    s = str(val).strip()[:10]
    for fmt in ('%Y-%m-%d', '%d/%m/%Y', '%d-%m-%Y'):
        try:
            return dt.datetime.strptime(s, fmt).date().isoformat()
        except ValueError:
            pass
    return None


def read_saldos_xls(path):
    import xlrd
    wb = xlrd.open_workbook(path)
    sh = wb.sheet_by_index(0)
    rows = []
    for r in range(1, sh.nrows):
        cod_raw = str(sh.cell_value(r, 2))
        cod = cod_raw.strip()
        saldo = float(sh.cell_value(r, 5))
        if not cod or saldo <= 0:
            continue
        rows.append({
            'row': r + 1,
            'cod_deposi': str(sh.cell_value(r, 0)).strip(),
            'nom_deposi': str(sh.cell_value(r, 1)).strip(),
            'cod_articu': cod,
            'descrip': str(sh.cell_value(r, 3)).strip(),
            'unidad': str(sh.cell_value(r, 4)).strip(),
            'saldo': saldo,
        })
    return rows


def read_partidas_xls(path):
    import xlrd
    wb = xlrd.open_workbook(path)
    sh = wb.sheet_by_index(0)
    rows = []
    neg_count = 0
    zero_count = 0
    for r in range(1, sh.nrows):
        saldo = float(sh.cell_value(r, 7))
        if saldo == 0:
            zero_count += 1
            continue
        if saldo < 0:
            neg_count += 1
            continue
        cod = str(sh.cell_value(r, 3)).strip()
        if not cod:
            continue
        part = str(sh.cell_value(r, 0)).strip()
        desp = str(sh.cell_value(r, 1)).strip()
        vto = _fmt_xls_date(wb, sh.cell_value(r, 2), sh.cell_type(r, 2))
        rows.append({
            'row': r + 1,
            'partida': part,
            'despacho': desp,
            'vencimiento': vto,
            'cod_articu': cod,
            'descrip': str(sh.cell_value(r, 4)).strip(),
            'cod_deposi': str(sh.cell_value(r, 5)).strip(),
            'nom_deposi': str(sh.cell_value(r, 6)).strip(),
            'saldo': saldo,
        })
    return rows, zero_count, neg_count


def read_articulos_xlsx(path, needed_codes):
    import openpyxl
    wb = openpyxl.load_workbook(path, data_only=True, read_only=False)
    ws = wb['Artículos']
    it = ws.iter_rows(values_only=True)
    headers = list(next(it))
    hidx = {h: i for i, h in enumerate(headers)}

    def _get(row, col, default=None):
        i = hidx.get(col)
        return row[i] if (i is not None and i < len(row)) else default

    out = {}
    for row in it:
        raw_cod = _get(row, 'Código')
        if not raw_cod:
            continue
        cod = str(raw_cod).strip()
        if cod not in needed_codes:
            continue
        bar = _get(row, 'Código de barras')
        out[cod] = {
            'name': str(_get(row, 'Descripción') or '').strip(),
            'brand': str(_get(row, 'Descripción adicional') or '').strip(),
            'barcode': str(bar).strip() if bar not in (None, '') else '',
            'uom': str(_get(row, 'Código de UM de stock 1 (Precios y costos)') or 'UNI').strip(),
            'lleva_stock': str(_get(row, 'Lleva stock') or '').strip(),
            'lleva_partidas': str(_get(row, 'Lleva partidas') or '').strip(),
            'lleva_series': str(_get(row, 'Lleva series') or '').strip(),
            'iva_vta': _get(row, 'Código de IVA Ventas'),
            'iva_cmp': _get(row, 'Código de IVA Compras'),
            'perfil': str(_get(row, 'Perfil') or '').strip(),
        }
    return out


def main():
    saldos_path = os.path.join(STOCK_DIR, 'Saldos de stock.xls')
    partidas_path = os.path.join(STOCK_DIR, 'Saldos de Partidas.xls')
    articulos_path = os.path.join(STOCK_DIR, 'Artículos.xlsx')

    for p in (saldos_path, partidas_path, articulos_path):
        if not os.path.exists(p):
            raise FileNotFoundError(f'Falta archivo requerido: {p}')

    saldos = read_saldos_xls(saldos_path)
    partidas, p_zero, p_neg = read_partidas_xls(partidas_path)

    needed = {r['cod_articu'] for r in saldos} | {r['cod_articu'] for r in partidas}
    articulos = read_articulos_xlsx(articulos_path, needed)

    payload = {
        'generated_at': dt.datetime.now().isoformat(timespec='seconds'),
        'sources': {
            'saldos': os.path.basename(saldos_path),
            'partidas': os.path.basename(partidas_path),
            'articulos': os.path.basename(articulos_path),
        },
        'stats': {
            'saldos_pos': len(saldos),
            'partidas_pos': len(partidas),
            'partidas_zero_ignored': p_zero,
            'partidas_neg_ignored': p_neg,
            'unique_skus_pos': len(needed),
            'articulos_matched': len(articulos),
        },
        'saldos': saldos,
        'partidas': partidas,
        'articulos': articulos,
    }

    json_bytes = json.dumps(payload, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
    with open(JSON_OUT, 'wb') as f:
        f.write(json_bytes)

    comp = base64.b64encode(zlib.compress(json_bytes, 9)).decode('ascii')
    chunks = [comp[i:i + 120] for i in range(0, len(comp), 120)]
    b64_block = '\n'.join(f'    {c!r}' for c in chunks)

    loader_code = f'''# -*- coding: utf-8 -*-
# 00 - Desempaqueta prod_stock_dataset.json (siempre actualiza salvo KEEP_EXISTING_JSON=1)
import base64
import os
import zlib

h('00 - DATASET FINAL PRODUCCIÓN (Stock/)')

EMBEDDED_ZLIB_B64 = (
{b64_block}
)

target_json = os.path.join(TASK_DIR, 'prod_stock_dataset.json')
keep_existing = os.environ.get('KEEP_EXISTING_JSON', '0') == '1'

if not keep_existing or not os.path.exists(target_json):
    raw = zlib.decompress(base64.b64decode(EMBEDDED_ZLIB_B64))
    with open(target_json, 'wb') as f:
        f.write(raw)
    print('Escrito dataset embebido en:', target_json)
else:
    print('Conservando archivo existente en disco:', target_json)

ds = load_dataset()
print('Fuentes         :', ds['sources'])
print('Stats origen    :', ds['stats'])
'''
    os.makedirs(os.path.dirname(LOADER_OUT), exist_ok=True)
    with open(LOADER_OUT, 'w', encoding='utf-8', newline='\n') as f:
        f.write(loader_code)

    print('JSON      :', JSON_OUT, len(json_bytes), 'bytes')
    print('Loader    :', LOADER_OUT, len(chunks), 'líneas base64')
    print('Stats     :', payload['stats'])


if __name__ == '__main__':
    main()

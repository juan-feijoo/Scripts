# -*- coding: utf-8 -*-
"""Convierte planillas de saldos (.xls, .xlsx, .csv) a saldos_stock.json y actualiza scripts/00_cargar_dataset.py."""
import base64
import csv
import json
import os
import sys
import unicodedata
import zlib
from collections import Counter

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
DEFAULT_INPUT = os.path.abspath(os.path.join(BASE_DIR, '..', 'Saldos (2).xlsx'))
JSON_OUT = os.path.join(BASE_DIR, 'saldos_stock.json')
LOADER_OUT = os.path.join(BASE_DIR, 'scripts', '00_cargar_dataset.py')


def _norm_header(h):
    txt = unicodedata.normalize('NFKD', str(h or '')).encode('ascii', 'ignore').decode('ascii')
    return ' '.join(txt.strip().lower().replace('.', '').replace('_', ' ').split())


def _map_columns(headers):
    norm = [_norm_header(h) for h in headers]

    def _find(*candidates):
        for cand in candidates:
            for i, h in enumerate(norm):
                if h == cand:
                    return i
        return None

    idx_cod = _find('cod articu', 'cod articulo', 'codigo articulo', 'codigo')
    idx_desc = _find('descrip', 'descripcion', 'nombre')
    idx_dep_cod = _find('cod deposi', 'cod deposito')
    idx_dep_nom = _find('nom deposi', 'descripcion deposito', 'deposito')
    idx_uni = _find('unidad', 'uom')
    idx_saldo = _find('saldo', 'saldo control stock', 'cantidad')

    if idx_cod is None or idx_saldo is None:
        raise ValueError(f'No se pudieron mapear columnas obligatorias (código/saldo) en headers={headers!r}')

    return {
        'cod': idx_cod,
        'desc': idx_desc,
        'dep_cod': idx_dep_cod,
        'dep_nom': idx_dep_nom,
        'uni': idx_uni,
        'saldo': idx_saldo,
    }


def _extract_rows(headers, raw_iter):
    col = _map_columns(headers)
    rows = []
    for r in raw_iter:
        if not any(x is not None and str(x).strip() != '' for x in r):
            continue
        def _val(i, default=''):
            if i is None or i >= len(r) or r[i] is None:
                return default
            return r[i]

        cod_raw = str(_val(col['cod'], ''))
        if not cod_raw.strip():
            continue
        desc = str(_val(col['desc'], '')).strip()
        dep_cod = str(_val(col['dep_cod'], '')).strip()
        dep_nom = str(_val(col['dep_nom'], '')).strip()
        uni = str(_val(col['uni'], 'UNI')).strip() or 'UNI'
        saldo_val = _val(col['saldo'], 0.0)
        if isinstance(saldo_val, str):
            saldo_val = float(saldo_val.strip().replace(',', '.') or 0.0)
        else:
            saldo_val = float(saldo_val)
        rows.append((dep_cod, dep_nom, cod_raw, desc, uni, saldo_val))
    return rows


def read_xls(path):
    import xlrd
    wb = xlrd.open_workbook(path)
    sh = wb.sheet_by_index(0)
    headers = [str(sh.cell_value(0, c)).strip() for c in range(sh.ncols)]
    raw_iter = ([sh.cell_value(r, c) for c in range(sh.ncols)] for r in range(1, sh.nrows))
    return headers, _extract_rows(headers, raw_iter)


def read_xlsx(path):
    import openpyxl
    # IMPORTANTE: read_only=False porque ciertos exports omiten el tag <dimension> y read_only corta en A1
    wb = openpyxl.load_workbook(path, data_only=True, read_only=False)
    sheet_name = 'Saldos' if 'Saldos' in wb.sheetnames else wb.sheetnames[0]
    ws = wb[sheet_name]
    it = ws.iter_rows(values_only=True)
    headers = [str(x or '').strip() for x in next(it)]
    return headers, _extract_rows(headers, it)


def read_csv_file(path):
    with open(path, 'r', encoding='utf-8-sig', newline='') as f:
        sample = f.read(2048)
        f.seek(0)
        delim = ';' if sample.count(';') > sample.count(',') else ','
        reader = csv.reader(f, delimiter=delim)
        headers = [h.strip() for h in next(reader)]
        return headers, _extract_rows(headers, reader)


def main():
    src = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_INPUT
    if not os.path.exists(src):
        raise FileNotFoundError(f'No existe el archivo de entrada: {src}')

    ext = os.path.splitext(src)[1].lower()
    if ext == '.xls':
        headers, raw_rows = read_xls(src)
    elif ext == '.xlsx':
        headers, raw_rows = read_xlsx(src)
    elif ext == '.csv':
        headers, raw_rows = read_csv_file(src)
    else:
        raise ValueError(f'Extensión no soportada: {ext}')

    records = []
    depos = Counter()
    unidades = Counter()
    dup_check = Counter()
    spaces_count = 0
    neg_count = 0
    zero_count = 0
    pos_count = 0
    frac_count = 0

    for idx, (cod_dep, nom_dep, cod_raw, desc, uni, saldo_f) in enumerate(raw_rows, start=2):
        cod_clean = cod_raw.strip()
        if cod_raw != cod_clean:
            spaces_count += 1
        if saldo_f < 0:
            neg_count += 1
        elif saldo_f == 0:
            zero_count += 1
        else:
            pos_count += 1
            if not saldo_f.is_integer():
                frac_count += 1
        depos[(cod_dep, nom_dep)] += 1
        unidades[uni] += 1
        dup_check[(cod_dep, nom_dep, cod_clean)] += 1
        records.append({
            'row': idx,
            'cod_deposi': cod_dep,
            'nom_deposi': nom_dep,
            'cod_articu_raw': cod_raw,
            'cod_articu': cod_clean,
            'descrip': desc,
            'unidad': uni,
            'saldo': saldo_f,
        })

    payload = {
        'source_file': os.path.basename(src),
        'headers': headers,
        'total_rows': len(records),
        'records': records,
    }
    json_bytes = json.dumps(payload, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
    with open(JSON_OUT, 'wb') as f:
        f.write(json_bytes)

    comp = base64.b64encode(zlib.compress(json_bytes, 9)).decode('ascii')
    chunks = [comp[i:i + 120] for i in range(0, len(comp), 120)]
    b64_block = '\n'.join(f'    {c!r}' for c in chunks)

    loader_code = f'''# -*- coding: utf-8 -*-
# 00 - Desempaqueta el dataset embebido en saldos_stock.json (siempre actualiza salvo KEEP_EXISTING_JSON=1)
import base64
import os
import zlib

h('00 - DATASET DE STOCK INICIAL')

EMBEDDED_ZLIB_B64 = (
{b64_block}
)

target_json = os.path.join(TASK_DIR, 'saldos_stock.json')
keep_existing = os.environ.get('KEEP_EXISTING_JSON', '0') == '1'

if not keep_existing or not os.path.exists(target_json):
    raw = zlib.decompress(base64.b64decode(EMBEDDED_ZLIB_B64))
    with open(target_json, 'wb') as f:
        f.write(raw)
    print('Escrito dataset embebido en:', target_json)
else:
    print('Conservando archivo existente en disco:', target_json)

rows, meta = load_stock_rows()
print('Archivo origen :', meta.get('source_file'))
print('Total filas    :', len(rows))
print('Positivos (>0) :', sum(1 for r in rows if r['saldo'] > 0))
print('Ceros (==0)    :', sum(1 for r in rows if r['saldo'] == 0))
print('Negativos (<0) :', sum(1 for r in rows if r['saldo'] < 0))
print('Decimales (>0) :', sum(1 for r in rows if r['saldo'] > 0 and not float(r['saldo']).is_integer()))
print('Espacios inicio/fin:', sum(1 for r in rows if r['cod_articu_raw'] != r['cod_articu']))
'''
    os.makedirs(os.path.dirname(LOADER_OUT), exist_ok=True)
    with open(LOADER_OUT, 'w', encoding='utf-8', newline='\n') as f:
        f.write(loader_code)

    print(f'Fuente     : {src}')
    print(f'JSON       : {JSON_OUT} ({len(json_bytes)} bytes)')
    print(f'Loader     : {LOADER_OUT} ({len(chunks)} líneas base64)')
    print(f'Filas      : {len(records)} | Pos: {pos_count} | Cero: {zero_count} | Neg: {neg_count} | Dec(>0): {frac_count} | Espacios: {spaces_count}')
    print(f'Depósitos  : {dict(depos)}')
    print(f'Unidades   : {dict(unidades)}')
    print(f'Duplicados : {[k for k, v in dup_check.items() if v > 1]}')


if __name__ == '__main__':
    main()

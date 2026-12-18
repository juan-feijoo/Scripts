# -*- coding: utf-8 -*-
"""Convierte Por partida (4).xlsx (lotes/partidas y vencimientos) a lotes_stock.json y scripts/00_cargar_dataset.py."""
import base64
import datetime as dt
import json
import os
import sys
import unicodedata
import zlib
from collections import Counter

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
DEFAULT_INPUT = os.path.abspath(os.path.join(BASE_DIR, '..', 'Por partida (4).xlsx'))
JSON_OUT = os.path.join(BASE_DIR, 'lotes_stock.json')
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

    idx_part = _find('partida', 'lote', 'lot')
    idx_desp = _find('numero de despacho', 'nro despacho', 'despacho')
    idx_venc = _find('fecha de vencimiento', 'vencimiento', 'fecha venc')
    idx_cod = _find('cod articu', 'cod articulo', 'codigo articulo', 'codigo')
    idx_desc = _find('descrip', 'descripcion', 'nombre')
    idx_saldo = _find('saldo', 'saldo control stock', 'cantidad')

    if idx_part is None or idx_cod is None or idx_saldo is None:
        raise ValueError(f'Faltan columnas obligatorias (Partida/Código/Saldo) en headers={headers!r}')

    return {
        'part': idx_part,
        'desp': idx_desp,
        'venc': idx_venc,
        'cod': idx_cod,
        'desc': idx_desc,
        'saldo': idx_saldo,
    }


def _fmt_date(val):
    if val is None or str(val).strip() == '':
        return None
    if isinstance(val, dt.datetime):
        return val.date().isoformat()
    if isinstance(val, dt.date):
        return val.isoformat()
    s = str(val).strip()[:10]
    for fmt in ('%Y-%m-%d', '%d/%m/%Y', '%d-%m-%Y'):
        try:
            return dt.datetime.strptime(s, fmt).date().isoformat()
        except ValueError:
            pass
    return s


def main():
    import openpyxl

    src = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_INPUT
    if not os.path.exists(src):
        raise FileNotFoundError(f'No existe el archivo de entrada: {src}')

    # read_only=False porque exports sin <dimension> cortan en A1 en modo read_only
    wb = openpyxl.load_workbook(src, data_only=True, read_only=False)
    sheet_name = 'Por partida' if 'Por partida' in wb.sheetnames else wb.sheetnames[0]
    ws = wb[sheet_name]
    it = ws.iter_rows(values_only=True)
    headers = [str(x or '').strip() for x in next(it)]
    col = _map_columns(headers)

    records = []
    dup_check = Counter()
    dot_lot = 0
    no_exp = 0
    pos_count = 0
    zero_count = 0
    neg_count = 0
    frac_count = 0
    spaces_count = 0

    for row_num, r in enumerate(it, start=2):
        def _val(i, default=None):
            if i is None or i >= len(r):
                return default
            return r[i]

        cod_raw = _val(col['cod'])
        if cod_raw is None or not str(cod_raw).strip():
            # Ignora filas de totales al pie (sin código de artículo)
            continue

        cod_raw_s = str(cod_raw)
        cod_clean = cod_raw_s.strip()
        if cod_raw_s != cod_clean:
            spaces_count += 1

        part_raw = '' if _val(col['part']) is None else str(_val(col['part']))
        part_clean = part_raw.strip()
        if part_clean in ('', '.'):
            dot_lot += 1

        desp = '' if _val(col['desp']) is None else str(_val(col['desp'])).strip()
        venc_iso = _fmt_date(_val(col['venc']))
        if not venc_iso:
            no_exp += 1

        desc = '' if _val(col['desc']) is None else str(_val(col['desc'])).strip()
        saldo_val = _val(col['saldo'], 0.0)
        if isinstance(saldo_val, str):
            saldo_f = float(saldo_val.strip().replace(',', '.') or 0.0)
        else:
            saldo_f = float(saldo_val or 0.0)

        if saldo_f > 0:
            pos_count += 1
            if not saldo_f.is_integer():
                frac_count += 1
        elif saldo_f == 0:
            zero_count += 1
        else:
            neg_count += 1

        dup_check[(cod_clean, part_clean)] += 1
        records.append({
            'row': row_num,
            'partida_raw': part_raw,
            'partida': part_clean,
            'despacho': desp,
            'vencimiento': venc_iso,
            'cod_articu_raw': cod_raw_s,
            'cod_articu': cod_clean,
            'descrip': desc,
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
# 00 - Desempaqueta lotes_stock.json (siempre actualiza salvo KEEP_EXISTING_JSON=1)
import base64
import os
import zlib

h('00 - DATASET DE STOCK POR PARTIDA / LOTE')

EMBEDDED_ZLIB_B64 = (
{b64_block}
)

target_json = os.path.join(TASK_DIR, 'lotes_stock.json')
keep_existing = os.environ.get('KEEP_EXISTING_JSON', '0') == '1'

if not keep_existing or not os.path.exists(target_json):
    raw = zlib.decompress(base64.b64decode(EMBEDDED_ZLIB_B64))
    with open(target_json, 'wb') as f:
        f.write(raw)
    print('Escrito dataset embebido en:', target_json)
else:
    print('Conservando archivo existente en disco:', target_json)

rows, meta = load_lot_rows()
print('Archivo origen    :', meta.get('source_file'))
print('Total filas       :', len(rows))
print('SKUs únicos       :', len(set(r['cod_articu'] for r in rows)))
print('Positivos (>0)    :', sum(1 for r in rows if r['saldo'] > 0))
print('Decimales (>0)    :', sum(1 for r in rows if r['saldo'] > 0 and not float(r['saldo']).is_integer()))
print('Partida vacía / . :', sum(1 for r in rows if r['partida'] in ('', '.')))
print('Sin vencimiento   :', sum(1 for r in rows if not r['vencimiento']))
'''
    os.makedirs(os.path.dirname(LOADER_OUT), exist_ok=True)
    with open(LOADER_OUT, 'w', encoding='utf-8', newline='\n') as f:
        f.write(loader_code)

    print(f'Fuente     : {src}')
    print(f'JSON       : {JSON_OUT} ({len(json_bytes)} bytes)')
    print(f'Loader     : {LOADER_OUT} ({len(chunks)} líneas base64)')
    print(f'Filas      : {len(records)} | Pos: {pos_count} | Cero: {zero_count} | Neg: {neg_count} | Dec(>0): {frac_count}')
    print(f'Partida .  : {dot_lot} | Sin venc: {no_exp} | Espacios cod: {spaces_count}')
    print(f'Duplicados (cod, partida): {[k for k, v in dup_check.items() if v > 1]}')


if __name__ == '__main__':
    main()

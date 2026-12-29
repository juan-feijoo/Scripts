#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/revision_lotes_mal
mkdir -p ~/tmp/revision_lotes_mal/scripts && cd ~/tmp/revision_lotes_mal
cat > ~/tmp/revision_lotes_mal/run_all.sh <<'__EOF_AUDIT__'
#!/bin/bash
# Ejecuta todos los scripts scripts/[0-9]*.py con odoo-bin shell y genera un zip con los .txt/.csv resultantes.
# Uso:  bash ~/tmp/revision_lotes_mal/run_all.sh
#       DB=nombre_base bash ~/tmp/revision_lotes_mal/run_all.sh
set -u
BASE="$(cd "$(dirname "$0")" && pwd)"
TASK="$(basename "$BASE")"
TS="$(date +%Y%m%d_%H%M%S)"
NAME="resultados_${TS}"
OUT="$BASE/$NAME"
mkdir -p "$OUT"

DB="${DB:-${PGDATABASE:-}}"
DB_ARG=""
if [ -n "$DB" ]; then DB_ARG="-d $DB"; fi

# 00 - Entorno
{
  echo "Fecha: $(date)"
  echo "Host: $(hostname)"
  echo "DB: ${DB:-<odoo.conf>}"
  echo; echo "### odoo-bin --version"; odoo-bin --version 2>&1
  for repo in "$HOME/src/odoo" "$HOME/src/enterprise" "$HOME/src/user"; do
    [ -d "$repo/.git" ] && { echo; echo "### git $repo"; git -C "$repo" log -5 --oneline 2>&1; }
  done
  echo; echo "### src/user"; ls -la "$HOME/src/user" 2>&1
} > "$OUT/00_entorno.txt" 2>&1

# NN - Scripts Python dentro de odoo-bin shell (solo lectura)
for f in "$BASE"/scripts/[0-9]*.py; do
  [ -f "$f" ] || continue
  n="$(basename "$f" .py)"
  echo ">> Ejecutando $n ..."
  echo "exec(open('$BASE/scripts/_lib.py').read()); exec(open('$f').read())" \
    | OUT_DIR="$OUT" odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/$n.txt" 2>&1
done

# Zip con python (no depende del binario zip)
python3 -c "import shutil,sys; print(shutil.make_archive(sys.argv[1], 'zip', sys.argv[2], sys.argv[3]))" \
  "$BASE/${TASK}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos:"; ls -la "$OUT"
echo "Con errores:"; grep -l "Traceback\|!! ERROR" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${TS}.zip  (descargar desde pestaña Editor)"
__EOF_AUDIT__
cat > ~/tmp/revision_lotes_mal/scripts/_lib.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Helpers comunes. Se ejecuta dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
import base64
import html
import inspect
import os
import re
import traceback

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA (editar)
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', '')   # ilike sobre res.company.name
# Agregar acá los parámetros propios de la tarea (ids, nombres de documentos, etc.)


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def fmt(rec, fname, max_len=None):
    field = rec._fields[fname]
    try:
        val = rec[fname]
    except Exception as e:
        return '<error leyendo: %s>' % e
    if field.type == 'binary':
        return '<binario vacío>' if not val else '<binario %s bytes>' % len(val)
    if field.type == 'many2one':
        return '%s (id=%s)' % (val.display_name, val.id) if val else False
    if field.type in ('one2many', 'many2many'):
        if not val:
            return '[]'
        items = ', '.join('%s(id=%s)' % (r.display_name, r.id) for r in val[:20])
        return '%s registros: %s%s' % (len(val), items, ' ...' if len(val) > 20 else '')
    if max_len and isinstance(val, str) and len(val) > max_len:
        return val[:max_len] + '... <truncado, %s chars>' % len(val)
    return val


def dump(rec, prefixes=None, names=None, max_len=300, full=None):
    """Imprime campos de `rec` cuyo nombre está en `names` o empieza con algún `prefixes`
    (prefixes=[''] = todos). Campos en `full` sin truncar. Ignora nombres inexistentes."""
    full = full or []
    for fname in sorted(rec._fields):
        if (names and fname in names) or (prefixes and fname.startswith(tuple(prefixes))):
            print('  %-45s %s' % (fname, fmt(rec, fname, None if fname in full else max_len)))


def strip_html(s):
    return html.unescape(re.sub(r'<[^>]+>', ' ', s or '')).strip()


def get_company(name=None):
    name = name or COMPANY_NAME
    companies = env['res.company'].search([('name', 'ilike', name)]) if name else env.company
    if not companies:
        print('!! No se encontró compañía ilike %r' % name)
        return env['res.company']
    if len(companies) > 1:
        print('!! Varias compañías coinciden, uso la primera: %s' % companies.mapped('name'))
    return companies[0]


def safe(fn, *args, **kwargs):
    """Ejecuta fn y, si falla, imprime el traceback y devuelve None (el script sigue)."""
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None


def has_field(model, fname):
    return fname in env[model]._fields


def chatter(record):
    """Mensajes + tracking de un registro (quién cambió qué y cuándo)."""
    msgs = env['mail.message'].search([('model', '=', record._name), ('res_id', '=', record.id)], order='date, id')
    for msg in msgs:
        print('  [%s] id=%s tipo=%s autor=%s subtype=%s' % (msg.date, msg.id, msg.message_type,
                                                            msg.author_id.display_name, msg.subtype_id.name))
        body = strip_html(msg.body)
        if body:
            print('      cuerpo: %s' % body[:2000])
        for t in msg.tracking_value_ids:
            fname = t.field_id.name if 'field_id' in t._fields else '?'
            old = t.old_value_char or t.old_value_integer or t.old_value_float or t.old_value_datetime
            new = t.new_value_char or t.new_value_integer or t.new_value_float or t.new_value_datetime
            print('      tracking: %s: %r -> %r' % (fname, old, new))


def method_sources(model, methods, only_custom=True):
    """Para cada método, lista qué módulos lo definen (MRO) e imprime la fuente de los no core."""
    cls = type(env[model])
    for meth in methods:
        definers = [k for k in cls.__mro__ if meth in k.__dict__]
        if not definers:
            continue
        sub('%s.%s' % (model, meth))
        for k in definers:
            fn = k.__dict__[meth]
            try:
                path = (inspect.getsourcefile(fn) or '?').replace('\\', '/')
            except Exception:
                path = '?'
            print('  definido en: %s  (%s)' % (k.__module__, path))
            custom = '/src/user/' in path
            if not only_custom or custom:
                try:
                    print('    ' + inspect.getsource(fn).replace('\n', '\n    '))
                except Exception as e:
                    print('    <sin fuente: %s>' % e)

# ---------------------------------------------------------------------------
# DATOS DE Saldos de Partidas.xls (Hoja1, filas con col I == "Mal")
# Solo se incluyen los 27 articulos solapados y los 9 pares en Bien para detectar colisiones.
# ---------------------------------------------------------------------------
BIEN_ARTICLES = ['06-00009', '1001090', '1001097', '1001368', '1009648', '13X100PP', '1999551', '2000161808', '62-00016', '62-00019', '64-00040', '7D2222', '9026', 'B0211105', 'BH05', 'BOLSA DE BIOSEG', 'CINTA PAPEL 18M', 'EVR1019', 'EVR1036', 'GUANTESSUPM', 'JERINGA 5CC SR', 'LA10418', 'RE-3865', 'RHEST00085', 'SANICOL 96%', 'ZKPE1000', 'ZKPT10']

BIEN_AD_PAIRS = [('1001097', '2026060111'), ('1009648', '2606688750'), ('62-00016', '0126'), ('CINTA PAPEL 18M', '202203'), ('GUANTESSUPM', '4419'), ('LA10418', '115310'), ('RE-3865', '260610'), ('ZKPE1000', '250908'), ('ZKPT10', '250908')]

MAL_ROWS = [{'xls_row': 17,
  'partida': '.0326',
  'despacho': '0326',
  'vto': '2030-12-31',
  'cod_arti': '45-00064',
  'desc_art': 'TUBO 12X75 PP',
  'cod_dep': '01',
  'saldo': 2000},
 {'xls_row': 19,
  'partida': '.0426',
  'despacho': '0426',
  'vto': '2031-03-30',
  'cod_arti': 'TAB',
  'desc_art': 'TAPA ALETA BLANCA',
  'cod_dep': '01',
  'saldo': 10000},
 {'xls_row': 153,
  'partida': '.1117',
  'despacho': 'LTR2024P',
  'vto': '2026-12-31',
  'cod_arti': '47-00099',
  'desc_art': 'PRESERVATIVO S/LUBRICAR X 144u.',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 469,
  'partida': '.1401',
  'despacho': '040821',
  'vto': '2088-12-30',
  'cod_arti': 'BAJA LENGUA',
  'desc_art': 'BAJALENGUA ADULTO X 100U',
  'cod_dep': '01',
  'saldo': 4},
 {'xls_row': 1174,
  'partida': '.1989',
  'despacho': 'J560',
  'vto': '2027-03-31',
  'cod_arti': 'JERINGA 5CC SR',
  'desc_art': 'JERINGA DESC EST 5CC S/AG',
  'cod_dep': '01',
  'saldo': 100},
 {'xls_row': 1387,
  'partida': '.2179',
  'despacho': '115310',
  'vto': '2049-12-31',
  'cod_arti': 'LA10418',
  'desc_art': 'HALOGEN LAMP 12V/20W',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 1439,
  'partida': '.22222',
  'despacho': '0126',
  'vto': '2031-02-28',
  'cod_arti': 'TAB',
  'desc_art': 'TAPA ALETA BLANCA',
  'cod_dep': '01',
  'saldo': 1000},
 {'xls_row': 1730,
  'partida': '.2483',
  'despacho': '20220110',
  'vto': '2055-12-30',
  'cod_arti': 'TERMOMETRO DIGI',
  'desc_art': 'TERMOMETRO DIGITAL ETEMP',
  'cod_dep': '01',
  'saldo': 5},
 {'xls_row': 1766,
  'partida': '.2515',
  'despacho': '012022',
  'vto': '2055-12-30',
  'cod_arti': 'CUBRE 24X50',
  'desc_art': 'CUBRE OBJETOS 24X50  X 100U',
  'cod_dep': '01',
  'saldo': 4},
 {'xls_row': 1919,
  'partida': '.2652',
  'despacho': '023',
  'vto': '2027-04-30',
  'cod_arti': 'B0221206',
  'desc_art': 'TODD HEWITT CALDO x 500g',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 2598,
  'partida': '.3263',
  'despacho': '202203',
  'vto': '',
  'cod_arti': 'CINTA PAPEL 18M',
  'desc_art': 'CINTA PAPEL 18MM X 50MTS',
  'cod_dep': '01',
  'saldo': 16},
 {'xls_row': 2599,
  'partida': '.3264',
  'despacho': '220801',
  'vto': '2027-08-01',
  'cod_arti': 'AGUJA 40/8',
  'desc_art': 'AGUJA 40/8 DESC. X 100 u.',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 3079,
  'partida': '.3696',
  'despacho': '052',
  'vto': '2027-06-30',
  'cod_arti': 'B0216805',
  'desc_art': 'EC MEDIO x 100g',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 4099,
  'partida': '.4593',
  'despacho': '4419',
  'vto': '2028-10-31',
  'cod_arti': 'GUANTESSUPM',
  'desc_art': 'GUANTE LATEX M CJ x 100U',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 4100,
  'partida': '.4594',
  'despacho': '6311',
  'vto': '2027-11-30',
  'cod_arti': 'GUANTESSUPS',
  'desc_art': 'GUANTE LATEX S CJ x 100U',
  'cod_dep': '01',
  'saldo': 30},
 {'xls_row': 6438,
  'partida': '.6697',
  'despacho': '380',
  'vto': '2029-10-31',
  'cod_arti': 'B0211105',
  'desc_art': 'COLUMBIA AGAR BASE x 100g',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 6517,
  'partida': '.6768',
  'despacho': '366',
  'vto': '2030-01-31',
  'cod_arti': 'B0211406',
  'desc_art': 'MAC CONKEY AGAR x 500g',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 6551,
  'partida': '.6799',
  'despacho': '0325',
  'vto': '2030-02-28',
  'cod_arti': '62-00001',
  'desc_art': 'TAPA OCTOGONAL ROJA',
  'cod_dep': '01',
  'saldo': 350},
 {'xls_row': 6633,
  'partida': '.6872',
  'despacho': '23001',
  'vto': '',
  'cod_arti': '64-00040',
  'desc_art': 'CUBRE OBJETOS 24X40 X100U',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 6673,
  'partida': '.6908',
  'despacho': '250113',
  'vto': '2028-01-31',
  'cod_arti': 'ZKPD65B',
  'desc_art': 'PLACA DE PETRI EST. 60X15 x 10u.',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 6844,
  'partida': '.7060',
  'despacho': '530',
  'vto': '2028-04-30',
  'cod_arti': 'B1446281',
  'desc_art': 'GRAM BRITANIA REPUESTO 3 x 10ml',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 7008,
  'partida': '.7208',
  'despacho': '0125',
  'vto': '2029-12-31',
  'cod_arti': '62-00014',
  'desc_art': 'TAPON BACT. AUT. BLANCO TB12',
  'cod_dep': '01',
  'saldo': 300},
 {'xls_row': 7353,
  'partida': '.7518',
  'despacho': '368',
  'vto': '2030-09-30',
  'cod_arti': 'B0211405',
  'desc_art': 'MAC CONKEY AGAR x 100g',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 7374,
  'partida': '.7537',
  'despacho': '20250330',
  'vto': '2099-12-31',
  'cod_arti': 'EVR6005',
  'desc_art': 'PROBETA VIDRIO 500ml B/PLAST.',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 7391,
  'partida': '.7552',
  'despacho': '368',
  'vto': '2030-09-30',
  'cod_arti': 'B0211406',
  'desc_art': 'MAC CONKEY AGAR x 500g',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 7404,
  'partida': '.7564',
  'despacho': '157',
  'vto': '2027-07-30',
  'cod_arti': 'IN 0100',
  'desc_art': 'PACK CALIBRACION ISE IN-0100',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 7491,
  'partida': '.7641',
  'despacho': '20250330',
  'vto': '2099-12-31',
  'cod_arti': 'EVR1122',
  'desc_art': 'ARCHIVO PLASTICO P/25 PORTAOBJETOS',
  'cod_dep': '01',
  'saldo': 25},
 {'xls_row': 7493,
  'partida': '.7643',
  'despacho': '240815',
  'vto': '2029-07-01',
  'cod_arti': 'AGUJA 16/5.',
  'desc_art': 'AGUJA 16/5 DESC. X 100 u.',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 7536,
  'partida': '.7682',
  'despacho': '20250330',
  'vto': '2099-12-31',
  'cod_arti': 'EVR6063',
  'desc_art': 'PIPETA SEROLOGICA 10ML',
  'cod_dep': '01',
  'saldo': 4},
 {'xls_row': 7537,
  'partida': '.7683',
  'despacho': '20250330',
  'vto': '2099-12-31',
  'cod_arti': 'EVR6024',
  'desc_art': 'ERLENMEYER VIDRIO 1000 mL',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 7567,
  'partida': '.771',
  'despacho': '202108',
  'vto': '2088-12-30',
  'cod_arti': 'CINTA PAPEL 24M',
  'desc_art': 'CINTA PAPEL 24MM X 50MTS',
  'cod_dep': '01',
  'saldo': 31},
 {'xls_row': 7659,
  'partida': '.7793',
  'despacho': '063',
  'vto': '2030-02-28',
  'cod_arti': 'B0217306',
  'desc_art': 'MAC CONKEY C/SORB. AGAR x 500g',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 7667,
  'partida': '.780',
  'despacho': '220102',
  'vto': '2027-01-30',
  'cod_arti': 'AGUJA 25/9',
  'desc_art': 'AGUJA 25/9 DESC. X 100 u.',
  'cod_dep': '01',
  'saldo': 8},
 {'xls_row': 7691,
  'partida': '.7821',
  'despacho': '250722',
  'vto': '2035-07-31',
  'cod_arti': 'ZKPE1000',
  'desc_art': 'TIPS AZUL S/CORONA X 500u.',
  'cod_dep': '01',
  'saldo': 7},
 {'xls_row': 7693,
  'partida': '.7823',
  'despacho': '250401',
  'vto': '2027-04-30',
  'cod_arti': 'KS090SST',
  'desc_art': 'TUBO "VACIO" 16X100 C/GEL+ACTIV. 9ML',
  'cod_dep': '01',
  'saldo': 4},
 {'xls_row': 7737,
  'partida': '.7862',
  'despacho': '0525',
  'vto': '2027-03-31',
  'cod_arti': 'C3810',
  'desc_art': 'TUBO 13X75 C/CITRATO 3.8%  1ML',
  'cod_dep': '01',
  'saldo': 2000},
 {'xls_row': 7797,
  'partida': '.7912',
  'despacho': '',
  'vto': '',
  'cod_arti': '06-00009',
  'desc_art': 'GRANULOS A GRANEL X KG',
  'cod_dep': '01',
  'saldo': 8},
 {'xls_row': 7812,
  'partida': '.7926',
  'despacho': '85',
  'vto': '2027-05-31',
  'cod_arti': '23518',
  'desc_art': 'FOSFORO (1X50ML +1X20ML) PHOSPHOM./UV',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 7858,
  'partida': '.7968',
  'despacho': '',
  'vto': '',
  'cod_arti': 'BOLSA DE BIOSEG',
  'desc_art': 'BOLSA DE BIOSEGURIDAD 15X25 CM',
  'cod_dep': '01',
  'saldo': 1500},
 {'xls_row': 8492,
  'partida': '00006885200631',
  'despacho': '0000688520',
  'vto': '2031-06-30',
  'cod_arti': '1999551',
  'desc_art': 'NOION - 5 Lts.',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 9038,
  'partida': '0010627',
  'despacho': '001',
  'vto': '2027-06-30',
  'cod_arti': 'B0227205',
  'desc_art': 'CHROMOBRIT IU ORIENTACION P/2 LT',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 9076,
  'partida': '0040827',
  'despacho': '004',
  'vto': '2027-08-31',
  'cod_arti': 'B1135527',
  'desc_art': 'AZTREONAM 30µg+ AVIB. 20UG x 50 D.',
  'cod_dep': '01',
  'saldo': 11},
 {'xls_row': 9257,
  'partida': '01260231',
  'despacho': '0126',
  'vto': '2031-02-28',
  'cod_arti': '62-00001',
  'desc_art': 'TAPA OCTOGONAL ROJA',
  'cod_dep': '01',
  'saldo': 4000},
 {'xls_row': 9258,
  'partida': '01260231',
  'despacho': '0126',
  'vto': '2031-02-28',
  'cod_arti': '62-00016',
  'desc_art': 'TAPA ALETA AZUL',
  'cod_dep': '01',
  'saldo': 1500},
 {'xls_row': 9262,
  'partida': '01261230',
  'despacho': '0126',
  'vto': '2030-12-31',
  'cod_arti': '45-00064',
  'desc_art': 'TUBO 12X75 PP',
  'cod_dep': '01',
  'saldo': 3000},
 {'xls_row': 9264,
  'partida': '01261230',
  'despacho': '0126',
  'vto': '2030-12-31',
  'cod_arti': '62-00014',
  'desc_art': 'TAPON BACT. AUT. BLANCO TB12',
  'cod_dep': '01',
  'saldo': 1400},
 {'xls_row': 9481,
  'partida': '02260927',
  'despacho': '0226',
  'vto': '2027-09-30',
  'cod_arti': 'HL25',
  'desc_art': 'TUBO 13X75 C/HEPARINA 2,5ml',
  'cod_dep': '01',
  'saldo': 1600},
 {'xls_row': 9734,
  'partida': '03260329',
  'despacho': '0326',
  'vto': '2029-03-31',
  'cod_arti': 'BSG09',
  'desc_art': 'MICROTUBO C/GRAN. ACEL. COAG. 0,9ml',
  'cod_dep': '01',
  'saldo': 800},
 {'xls_row': 9735,
  'partida': '03260429',
  'despacho': '0326',
  'vto': '2029-04-30',
  'cod_arti': 'POLIU',
  'desc_art': 'POLICUBETA FONDOU X96 POCILLOS',
  'cod_dep': '01',
  'saldo': 50},
 {'xls_row': 9752,
  'partida': '03276029',
  'despacho': '032726029',
  'vto': '2029-03-26',
  'cod_arti': '9026',
  'desc_art': 'GENTAMICINA 10 UG X 50 D.',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 9807,
  'partida': '0381028',
  'despacho': '038',
  'vto': '2028-10-31',
  'cod_arti': 'B0223105',
  'desc_art': 'DNASA AGAR X 100g',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 9826,
  'partida': '0401127',
  'despacho': '040',
  'vto': '2027-11-30',
  'cod_arti': 'B1135427',
  'desc_art': 'CEFTAZIDIMA 10µg + AVIB. 4 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 5},
 {'xls_row': 9828,
  'partida': '0401227',
  'despacho': '040',
  'vto': '2027-12-31',
  'cod_arti': 'B1182827',
  'desc_art': 'FOSFOMICINA 200 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 9969,
  'partida': '04261027',
  'despacho': '0426',
  'vto': '2027-10-31',
  'cod_arti': 'H2PP',
  'desc_art': 'TUBO 13X75 C/EDTA K3 2ML',
  'cod_dep': '01',
  'saldo': 1700},
 {'xls_row': 9976,
  'partida': '042726163',
  'despacho': '04276163',
  'vto': '2029-04-26',
  'cod_arti': '9061',
  'desc_art': 'ERTAPENEM 10 UG X 50 D.',
  'cod_dep': '01',
  'saldo': 12},
 {'xls_row': 9988,
  'partida': '0430228',
  'despacho': '043',
  'vto': '2027-10-31',
  'cod_arti': 'B1241227',
  'desc_art': 'RIFAMPICINA 15 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 6},
 {'xls_row': 9997,
  'partida': '0431027',
  'despacho': '043',
  'vto': '2027-10-31',
  'cod_arti': 'B1241227',
  'desc_art': 'RIFAMPICINA 15 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 5},
 {'xls_row': 10049,
  'partida': '0500128',
  'despacho': '050',
  'vto': '2028-01-31',
  'cod_arti': 'B1138427',
  'desc_art': 'CEFOTAXIMA 30µg + AC.CLAV. 10 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 10138,
  'partida': '0520628',
  'despacho': '052',
  'vto': '2028-06-30',
  'cod_arti': 'B1240927',
  'desc_art': 'VANCOMICINA 5 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 4},
 {'xls_row': 10139,
  'partida': '0520928',
  'despacho': '052',
  'vto': '2028-09-30',
  'cod_arti': 'B0414061',
  'desc_art': 'TIOGLICOLATO C/INDIC. x 100ml (SOLO IND.)',
  'cod_dep': '01',
  'saldo': 85},
 {'xls_row': 10142,
  'partida': '0521227',
  'despacho': '052',
  'vto': '2027-12-31',
  'cod_arti': 'B1081124',
  'desc_art': 'IU HOSPITALARIO X 25 D.',
  'cod_dep': '01',
  'saldo': 5},
 {'xls_row': 10173,
  'partida': '05260128',
  'despacho': '0526',
  'vto': '2028-01-31',
  'cod_arti': 'BHL1L',
  'desc_art': 'MICROTUBO C/HEP. DE LITIO 1ML',
  'cod_dep': '01',
  'saldo': 300},
 {'xls_row': 10175,
  'partida': '05260328',
  'despacho': '0526',
  'vto': '2028-03-31',
  'cod_arti': 'BH05',
  'desc_art': 'MICROTUBO C/EDTA-K3 .0.5ML',
  'cod_dep': '01',
  'saldo': 700},
 {'xls_row': 10180,
  'partida': '05261127',
  'despacho': '0526',
  'vto': '2027-11-30',
  'cod_arti': 'BC381',
  'desc_art': 'MICROTUBO C/CITRATO 3.8% 1ML',
  'cod_dep': '01',
  'saldo': 1450},
 {'xls_row': 10196,
  'partida': '0530527',
  'despacho': '053',
  'vto': '2027-05-31',
  'cod_arti': 'B1081324',
  'desc_art': 'IU PEDIATRICO X 25 D.',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 10208,
  'partida': '0550128',
  'despacho': '055',
  'vto': '2028-01-31',
  'cod_arti': 'B1138327',
  'desc_art': 'CEFTAZIDIMA 30µg + AC.CLAV. 10 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 7},
 {'xls_row': 10218,
  'partida': '0590527',
  'despacho': '059',
  'vto': '2027-05-31',
  'cod_arti': 'B1138727',
  'desc_art': 'AZITROMICINA 15 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 10223,
  'partida': '0600528',
  'despacho': '060',
  'vto': '2028-05-31',
  'cod_arti': 'B1138727',
  'desc_art': 'AZITROMICINA 15 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 10303,
  'partida': '0620528',
  'despacho': '062',
  'vto': '2028-05-31',
  'cod_arti': 'B1181627',
  'desc_art': 'LEVOFLOXACINA 5 µg X 50 D.',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 10325,
  'partida': '06260328',
  'despacho': '0626',
  'vto': '2028-03-31',
  'cod_arti': 'BH1',
  'desc_art': 'MICROTUBO C/EDTA-K3 1ML',
  'cod_dep': '01',
  'saldo': 2650},
 {'xls_row': 10326,
  'partida': '06260328',
  'despacho': '0626',
  'vto': '2028-03-31',
  'cod_arti': 'BHL1L',
  'desc_art': 'MICROTUBO C/HEP. DE LITIO 1ML',
  'cod_dep': '01',
  'saldo': 2500},
 {'xls_row': 10327,
  'partida': '06260428',
  'despacho': '0626',
  'vto': '2028-04-30',
  'cod_arti': 'BH05',
  'desc_art': 'MICROTUBO C/EDTA-K3 .0.5ML',
  'cod_dep': '01',
  'saldo': 1600},
 {'xls_row': 10349,
  'partida': '0641130',
  'despacho': '064',
  'vto': '2030-11-30',
  'cod_arti': 'B0217306',
  'desc_art': 'MAC CONKEY C/SORB. AGAR x 500g',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 10503,
  'partida': '07260328',
  'despacho': '0726',
  'vto': '2028-03-31',
  'cod_arti': 'BH1',
  'desc_art': 'MICROTUBO C/EDTA-K3 1ML',
  'cod_dep': '01',
  'saldo': 800},
 {'xls_row': 10505,
  'partida': '07260631',
  'despacho': '0726',
  'vto': '2031-06-30',
  'cod_arti': '62-00019',
  'desc_art': 'TAPA OCTOGONAL LAVANDA',
  'cod_dep': '01',
  'saldo': 5000},
 {'xls_row': 10519,
  'partida': '0730328',
  'despacho': '073',
  'vto': '2028-03-31',
  'cod_arti': 'B1241727',
  'desc_art': 'EDTA SMA X 50 D.',
  'cod_dep': '01',
  'saldo': 4},
 {'xls_row': 10520,
  'partida': '0731127',
  'despacho': '073',
  'vto': '2027-11-30',
  'cod_arti': 'B1241627',
  'desc_art': 'ACIDO BORONICO 300 µg X 50 D.',
  'cod_dep': '01',
  'saldo': 19},
 {'xls_row': 10544,
  'partida': '07825190327',
  'despacho': '07825',
  'vto': '2027-03-19',
  'cod_arti': '7D2222',
  'desc_art': 'EDTA CAPILLARY X100 CAPILARES',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 10551,
  'partida': '0800628',
  'despacho': '080',
  'vto': '2028-06-30',
  'cod_arti': 'B1138527',
  'desc_art': 'ESTREPTOMICINA 300µg x 50 D.',
  'cod_dep': '01',
  'saldo': 8},
 {'xls_row': 10651,
  'partida': '08260228',
  'despacho': '0826',
  'vto': '2028-02-28',
  'cod_arti': 'BC381',
  'desc_art': 'MICROTUBO C/CITRATO 3.8% 1ML',
  'cod_dep': '01',
  'saldo': 1350},
 {'xls_row': 10690,
  'partida': '0890828',
  'despacho': '089',
  'vto': '2028-08-31',
  'cod_arti': 'B1138827',
  'desc_art': 'GENTAMICINA 120 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 8},
 {'xls_row': 10789,
  'partida': '09260428',
  'despacho': '0926',
  'vto': '2028-04-30',
  'cod_arti': 'BC381',
  'desc_art': 'MICROTUBO C/CITRATO 3.8% 1ML',
  'cod_dep': '01',
  'saldo': 1000},
 {'xls_row': 10791,
  'partida': '09260831',
  'despacho': '0926',
  'vto': '2031-08-31',
  'cod_arti': '13X100PP',
  'desc_art': 'TUBO 13X100 PP',
  'cod_dep': '01',
  'saldo': 1000},
 {'xls_row': 10814,
  'partida': '0950528',
  'despacho': '095',
  'vto': '2028-05-31',
  'cod_arti': 'B1138927',
  'desc_art': 'TEICOPLANINA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 4},
 {'xls_row': 10822,
  'partida': '0970927',
  'despacho': '097',
  'vto': '2027-09-30',
  'cod_arti': 'b1137227',
  'desc_art': 'AZTREONAM 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 4},
 {'xls_row': 10838,
  'partida': '1000727',
  'despacho': '100',
  'vto': '2027-07-31',
  'cod_arti': 'B1137127',
  'desc_art': 'CEFIXIMA 5 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 11},
 {'xls_row': 11084,
  'partida': '10260328',
  'despacho': '1026',
  'vto': '2028-03-31',
  'cod_arti': 'H3PP',
  'desc_art': 'TUBO 13X75 C/EDTA-K3 3ML',
  'cod_dep': '01',
  'saldo': 3000},
 {'xls_row': 11085,
  'partida': '10260931',
  'despacho': '1026',
  'vto': '2031-09-30',
  'cod_arti': 'TAR',
  'desc_art': 'TAPA ALETA ROJA',
  'cod_dep': '01',
  'saldo': 3000},
 {'xls_row': 11496,
  'partida': '1131127',
  'despacho': '113',
  'vto': '2027-11-30',
  'cod_arti': 'B1139927',
  'desc_art': 'AMOXIC. 20 µg + AC.CLAV. 10µg x 50 D.',
  'cod_dep': '01',
  'saldo': 14},
 {'xls_row': 11510,
  'partida': '1141127',
  'despacho': '114',
  'vto': '2027-11-30',
  'cod_arti': 'B1139927',
  'desc_art': 'AMOXIC. 20 µg + AC.CLAV. 10µg x 50 D.',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 11612,
  'partida': '1161027',
  'despacho': '116',
  'vto': '2027-10-31',
  'cod_arti': 'B1137627',
  'desc_art': 'CEFAZOLINA 30UL X 50 D.',
  'cod_dep': '01',
  'saldo': 4},
 {'xls_row': 11728,
  'partida': '12020000',
  'despacho': '1202',
  'vto': '',
  'cod_arti': '63-00001',
  'desc_art': 'PORTAOBJETOS FROSTED 7109',
  'cod_dep': '01',
  'saldo': 50},
 {'xls_row': 11748,
  'partida': '1210128',
  'despacho': '121',
  'vto': '2028-01-31',
  'cod_arti': 'B1180827',
  'desc_art': 'CEFEPIME 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 11810,
  'partida': '1220528',
  'despacho': '122',
  'vto': '2028-05-31',
  'cod_arti': 'B1180827',
  'desc_art': 'CEFEPIME 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 25},
 {'xls_row': 12067,
  'partida': '1331127',
  'despacho': '133',
  'vto': '2027-11-30',
  'cod_arti': 'B1081024',
  'desc_art': 'IU AMBULATORIA x 25 D.',
  'cod_dep': '01',
  'saldo': 4},
 {'xls_row': 12084,
  'partida': '1341027',
  'despacho': '134',
  'vto': '2027-10-31',
  'cod_arti': 'B1180727',
  'desc_art': 'MEROPENEM 10 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 12152,
  'partida': '1380228',
  'despacho': '138',
  'vto': '2028-02-29',
  'cod_arti': 'B1139427',
  'desc_art': 'PIPERACILINA + TAZOB.110µg x 50 D.',
  'cod_dep': '01',
  'saldo': 7},
 {'xls_row': 12179,
  'partida': '1390228',
  'despacho': '139',
  'vto': '2028-02-29',
  'cod_arti': 'B1139427',
  'desc_art': 'PIPERACILINA + TAZOB.110µg x 50 D.',
  'cod_dep': '01',
  'saldo': 5},
 {'xls_row': 12205,
  'partida': '1401027',
  'despacho': '140',
  'vto': '2027-10-31',
  'cod_arti': 'B1132527',
  'desc_art': 'FOSFOMICINA 50 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 12},
 {'xls_row': 12244,
  'partida': '1410727',
  'despacho': '141',
  'vto': '2027-07-31',
  'cod_arti': 'B1240624',
  'desc_art': 'PYR-A-ENTEROCOCOS x 25 D.',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 12269,
  'partida': '1420228',
  'despacho': '142',
  'vto': '2028-02-29',
  'cod_arti': 'B1240624',
  'desc_art': 'PYR-A-ENTEROCOCOS x 25 D.',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 12364,
  'partida': '1470331',
  'despacho': '147',
  'vto': '2031-03-31',
  'cod_arti': 'B0214005',
  'desc_art': 'TIOGLICOLATO C/INDIC. X 100g',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 12551,
  'partida': '1540827',
  'despacho': '154',
  'vto': '2027-08-31',
  'cod_arti': 'B1133327',
  'desc_art': 'NORFLOXACINA 10 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 12572,
  'partida': '1550528',
  'despacho': '155',
  'vto': '2028-05-31',
  'cod_arti': 'B1134027',
  'desc_art': 'VANCOMICINA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 7},
 {'xls_row': 12641,
  'partida': '1590927',
  'despacho': '159',
  'vto': '2027-09-30',
  'cod_arti': 'IN 0100',
  'desc_art': 'PACK CALIBRACION ISE IN-0100',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 12795,
  'partida': '1650127',
  'despacho': '165',
  'vto': '2027-01-31',
  'cod_arti': 'B1131927',
  'desc_art': 'CEFUROXIMA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 12814,
  'partida': '1660528',
  'despacho': '166',
  'vto': '2028-05-31',
  'cod_arti': 'B1132127',
  'desc_art': 'CLINDAMICINA 2 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 6},
 {'xls_row': 12815,
  'partida': '1660827',
  'despacho': '166',
  'vto': '2027-08-31',
  'cod_arti': 'B1131927',
  'desc_art': 'CEFUROXIMA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 12838,
  'partida': '1670528',
  'despacho': '167',
  'vto': '2028-05-31',
  'cod_arti': 'B1132127',
  'desc_art': 'CLINDAMICINA 2 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 12911,
  'partida': '170925',
  'despacho': '370825',
  'vto': '2028-08-01',
  'cod_arti': 'RECOLECT. 250',
  'desc_art': 'RECOLECTOR ORINA 250ml EST.',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 12932,
  'partida': '1720228',
  'despacho': '172',
  'vto': '2028-02-29',
  'cod_arti': 'B1131827',
  'desc_art': 'CEFTRIAXONA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 12},
 {'xls_row': 12956,
  'partida': '1730527',
  'despacho': '173',
  'vto': '2027-05-31',
  'cod_arti': 'B1132227',
  'desc_art': 'CLORANFENICOL 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 8},
 {'xls_row': 13024,
  'partida': '1790628',
  'despacho': '179',
  'vto': '2028-06-30',
  'cod_arti': 'B1134227',
  'desc_art': 'RIFAMPICINA 5 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 13041,
  'partida': '1801027',
  'despacho': '180',
  'vto': '2027-10-31',
  'cod_arti': 'B1240127',
  'desc_art': 'O.N.P.G. x 50 D.',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 13153,
  'partida': '1880628',
  'despacho': '188',
  'vto': '2028-06-30',
  'cod_arti': 'B1132327',
  'desc_art': 'COLISTINA 10UG X 50 D.',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 13155,
  'partida': '1881027',
  'despacho': '188',
  'vto': '2027-10-31',
  'cod_arti': 'B1133827',
  'desc_art': 'PENICILINA 10 UI x 50 D.',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 13167,
  'partida': '1890128',
  'despacho': '189',
  'vto': '2028-01-31',
  'cod_arti': 'B1132427',
  'desc_art': 'ERITROMICINA 15 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 6},
 {'xls_row': 13168,
  'partida': '1890728',
  'despacho': '189',
  'vto': '2028-07-31',
  'cod_arti': 'B1133827',
  'desc_art': 'PENICILINA 10 UI x 50 D.',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 13445,
  'partida': '2010428',
  'despacho': '201',
  'vto': '2028-04-30',
  'cod_arti': 'B1131527',
  'desc_art': 'CEFOXITINA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 7},
 {'xls_row': 13499,
  'partida': '2020928',
  'despacho': '202',
  'vto': '2028-09-30',
  'cod_arti': 'B1131527',
  'desc_art': 'CEFOXITINA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 7},
 {'xls_row': 13931,
  'partida': '2025.050111',
  'despacho': '2025050111',
  'vto': '2026-12-22',
  'cod_arti': '1001162',
  'desc_art': 'Total T4 Calib. 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14039,
  'partida': '202507250730',
  'despacho': '20250725',
  'vto': '2030-07-24',
  'cod_arti': 'EVR1019',
  'desc_art': 'TIPS AMARILLO C/CORONA 5-200 X 1000u.',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 14085,
  'partida': '2025100111090627',
  'despacho': '2025100111',
  'vto': '2027-06-09',
  'cod_arti': '1001189',
  'desc_art': 'Free Prostate Specific Ag (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14089,
  'partida': '2025100111130627',
  'despacho': '2025100111',
  'vto': '2027-06-13',
  'cod_arti': '1001089',
  'desc_art': 'Free T4 Calibrators 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14090,
  'partida': '2025100111240527',
  'despacho': '2025100111',
  'vto': '2027-05-24',
  'cod_arti': '1001035',
  'desc_art': 'CA15-3 Calibrators 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14104,
  'partida': '202511011.1',
  'despacho': '2025110111',
  'vto': '2027-06-18',
  'cod_arti': '1001144',
  'desc_art': 'Testosterone Calibrators 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14112,
  'partida': '2025110111091226',
  'despacho': '2025110111',
  'vto': '2026-12-09',
  'cod_arti': '1001140',
  'desc_art': 'SYSTEM DETECTION SOLUTION',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14116,
  'partida': '2025110111140727',
  'despacho': '2025110111',
  'vto': '2027-07-14',
  'cod_arti': 'ANTI-HBC221',
  'desc_art': 'ANTI-HBC CALIBRATOR CE 2X2ML',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14135,
  'partida': '2025120111010827',
  'despacho': '2025120111',
  'vto': '2027-08-01',
  'cod_arti': '1001042',
  'desc_art': 'Cancer Antig. 15-3 (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14136,
  'partida': '20251201110127',
  'despacho': '2025120111',
  'vto': '2027-01-26',
  'cod_arti': '1001175',
  'desc_art': 'Tumor Marker Multi Ctrol (H) 3x5',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14137,
  'partida': '20251201110127',
  'despacho': '2025120111',
  'vto': '2027-01-26',
  'cod_arti': '1001179',
  'desc_art': 'Tumor Marker Multi Ctrol (L) 3x5',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 14143,
  'partida': '20251201110927',
  'despacho': '2025120111',
  'vto': '2027-09-10',
  'cod_arti': '1001079',
  'desc_art': 'Ferritin (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14144,
  'partida': '2025120111180927',
  'despacho': '2025120111',
  'vto': '2027-09-18',
  'cod_arti': '1001048',
  'desc_art': 'Carcinoembryonic Antig. (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14167,
  'partida': '2026010111050827',
  'despacho': '2026010111',
  'vto': '2027-08-05',
  'cod_arti': '1001453',
  'desc_art': 'Tumor Marker Multi Control II (L)',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14168,
  'partida': '2026010111050827',
  'despacho': '2026010111',
  'vto': '2027-08-05',
  'cod_arti': '1001455',
  'desc_art': 'Tumor Marker Multi Control II (H)',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14170,
  'partida': '20260101110927',
  'despacho': '2026010111',
  'vto': '2027-09-14',
  'cod_arti': '1001374',
  'desc_art': 'ToRCH IgG/IgM Negat. Ctrol',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14174,
  'partida': '2026010111140927',
  'despacho': '2026010111',
  'vto': '2027-09-14',
  'cod_arti': '1001376',
  'desc_art': 'ToRCH IgM Posit. Ctrol',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14200,
  'partida': '20260201110427',
  'despacho': '2026020111',
  'vto': '2027-04-10',
  'cod_arti': '1001141',
  'desc_art': 'System Wash Solution (4x20ml)',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14204,
  'partida': '2026020111170327',
  'despacho': '2026020111',
  'vto': '2027-03-17',
  'cod_arti': '1001127',
  'desc_art': 'PTH Calibrators 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14214,
  'partida': '20260301110927',
  'despacho': '2026030111',
  'vto': '2027-09-20',
  'cod_arti': '1001142',
  'desc_art': 'Testosterone (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14215,
  'partida': '2026030111101127',
  'despacho': '2026030111',
  'vto': '2027-11-10',
  'cod_arti': '1001012',
  'desc_art': 'Alpha-fetoprotein (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14217,
  'partida': '2026030111141127',
  'despacho': '2026030111',
  'vto': '2027-11-14',
  'cod_arti': '1001040',
  'desc_art': 'Cancer Antig. 125 (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14241,
  'partida': '20260401110128',
  'despacho': '2026040111',
  'vto': '2028-01-02',
  'cod_arti': 'HIV121',
  'desc_art': 'HIV Ag/Ab (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 14243,
  'partida': '2026040111031227',
  'despacho': '2026040111',
  'vto': '2027-12-03',
  'cod_arti': 'ANTI-HBC121',
  'desc_art': 'ANTI-HBC 2X50 CE',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14246,
  'partida': '20260401111127',
  'despacho': '2026040111',
  'vto': '2027-11-24',
  'cod_arti': '1001375',
  'desc_art': 'ToRCH IgG Posit. Ctrol',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 14247,
  'partida': '20260401111127',
  'despacho': '2026040111',
  'vto': '2027-11-24',
  'cod_arti': '1001376',
  'desc_art': 'ToRCH IgM Posit. Ctrol',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14248,
  'partida': '20260401111127',
  'despacho': '2026040111',
  'vto': '2027-11-24',
  'cod_arti': 'HBSAGN321',
  'desc_art': 'HBsAg Negative Control 3x2ml',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14249,
  'partida': '20260401111127',
  'despacho': '2026040111',
  'vto': '2027-11-24',
  'cod_arti': 'HBSAGP321',
  'desc_art': 'HBsAg Positive Control 3x2ml',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14251,
  'partida': '2026040111151127',
  'despacho': '2026040111',
  'vto': '2027-11-15',
  'cod_arti': '1001160',
  'desc_art': 'Total PSA Calib.3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14252,
  'partida': '2026040111151127',
  'despacho': '2026040111',
  'vto': '2027-11-15',
  'cod_arti': 'HIV221',
  'desc_art': 'HIV Calibrator 2x2ml',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14253,
  'partida': '2026040111171127',
  'despacho': '2026040111',
  'vto': '2027-11-17',
  'cod_arti': 'HBSAG221',
  'desc_art': 'HBsAg Calibrator 3x2ml',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 14254,
  'partida': '2026040111201127',
  'despacho': '2026040111',
  'vto': '2027-11-20',
  'cod_arti': '1001161',
  'desc_art': 'Total T3 Calib. 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14255,
  'partida': '2026040111211127',
  'despacho': '2026040111',
  'vto': '2027-11-21',
  'cod_arti': 'ANTI-HBS221',
  'desc_art': 'Anti-HBs Calibrator 3x2ml',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14256,
  'partida': '2026040111301127',
  'despacho': '2026040111',
  'vto': '2027-11-30',
  'cod_arti': 'ANTI-HBCN321',
  'desc_art': 'ANTI-HBC NEGAT CTROL CE 3X2ML',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14257,
  'partida': '2026040111301127',
  'despacho': '2026040111',
  'vto': '2027-11-30',
  'cod_arti': 'ANTI-HBS121',
  'desc_art': 'Anti-HBs (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 14269,
  'partida': '202604300431',
  'despacho': '20260430',
  'vto': '2031-04-29',
  'cod_arti': 'EVR1036',
  'desc_art': 'CAPILARES C/ HEPARINA X 100',
  'cod_dep': '01',
  'saldo': 30},
 {'xls_row': 14270,
  'partida': '202604300431',
  'despacho': '20260430',
  'vto': '2031-04-29',
  'cod_arti': 'EVR2007',
  'desc_art': 'CUBREOBJETOS 24X50 X 100U',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 14273,
  'partida': '202604300431',
  'despacho': '20260430',
  'vto': '2031-04-29',
  'cod_arti': 'EVR4003',
  'desc_art': 'PIPETA AUT. VOL. 100-1000 UL',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14278,
  'partida': '20260501110128',
  'despacho': '2026050111',
  'vto': '2028-01-25',
  'cod_arti': '1001158',
  'desc_art': 'Total Prostate Specific Ag (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14281,
  'partida': '20260501110627',
  'despacho': '2026050111',
  'vto': '2027-06-20',
  'cod_arti': '1001025',
  'desc_art': 'Anti-TP Calibrators 2x2mL',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14282,
  'partida': '20260501110727',
  'despacho': '2026050111',
  'vto': '2027-07-16',
  'cod_arti': '1001157',
  'desc_art': 'Thyroid-Stimul. Hormone (CLIA) 2x100',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14283,
  'partida': '20260501110927',
  'despacho': '2026050111',
  'vto': '2027-09-01',
  'cod_arti': '1001173',
  'desc_art': 'TSH Calib. 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14285,
  'partida': '20260501111227',
  'despacho': '2026050111',
  'vto': '2027-12-26',
  'cod_arti': '1001090',
  'desc_art': 'Free Thyroxine (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 11},
 {'xls_row': 14286,
  'partida': '20260501111227',
  'despacho': '2026050111',
  'vto': '2027-12-26',
  'cod_arti': '1001374',
  'desc_art': 'ToRCH IgG/IgM Negat. Ctrol',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14287,
  'partida': '2026050111130627',
  'despacho': '2026050111',
  'vto': '2027-06-13',
  'cod_arti': '1001130',
  'desc_art': 'Reproduc. Hormone Multi Ctrl (H) 6x5',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14288,
  'partida': '2026050111130627',
  'despacho': '2026050111',
  'vto': '2027-06-13',
  'cod_arti': '1001134',
  'desc_art': 'Reproduc. Hormone Multi Ctrl (L) 6x5',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14289,
  'partida': '2026050111160627',
  'despacho': '2026050111',
  'vto': '2027-06-16',
  'cod_arti': '1001026',
  'desc_art': 'Anti-TP Negative Ctrol 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14290,
  'partida': '2026050111160627',
  'despacho': '2026050111',
  'vto': '2027-06-16',
  'cod_arti': '1001028',
  'desc_art': 'Anti-TP Positive Ctrol 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14291,
  'partida': '2026050111190627',
  'despacho': '2026050111',
  'vto': '2027-06-19',
  'cod_arti': '1001084',
  'desc_art': 'Folate Calibrators 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14292,
  'partida': '2026050111191227',
  'despacho': '2026050111',
  'vto': '2027-12-19',
  'cod_arti': '1001081',
  'desc_art': 'Ferritin Calibrators 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14293,
  'partida': '2026050111200128',
  'despacho': '2026050111',
  'vto': '2028-01-20',
  'cod_arti': '1001368',
  'desc_art': 'Toxoplasma gondii IgG (CLIA) 2x50',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 14307,
  'partida': '202605200531',
  'despacho': '20260520',
  'vto': '2031-05-19',
  'cod_arti': 'RY-RS01-01',
  'desc_art': 'HISOPO DE MAD+ALG NO EST. x100',
  'cod_dep': '01',
  'saldo': 30},
 {'xls_row': 14313,
  'partida': '20260601110128',
  'despacho': '2026060111',
  'vto': '2028-01-12',
  'cod_arti': '1001089',
  'desc_art': 'Free T4 Calibrators 3x2',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14314,
  'partida': '20260601110727',
  'despacho': '2026060111',
  'vto': '2027-07-29',
  'cod_arti': '1001097',
  'desc_art': 'Immunoassay Multi Ctrol (L) 3x2',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 14323,
  'partida': '20260731010627',
  'despacho': '2026073101',
  'vto': '2027-06-30',
  'cod_arti': '9280025',
  'desc_art': 'REFERENCE ELECTRODE 040-000539-00',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 14472,
  'partida': '2080427',
  'despacho': '208',
  'vto': '2027-04-30',
  'cod_arti': 'B1133627',
  'desc_art': 'OXACILINA 1 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 15},
 {'xls_row': 14477,
  'partida': '2081227',
  'despacho': '208',
  'vto': '2027-12-31',
  'cod_arti': 'B1131027',
  'desc_art': 'AMPICILINA +SULBAC. 10/10UG X 50 D.',
  'cod_dep': '01',
  'saldo': 6},
 {'xls_row': 14559,
  'partida': '2100328',
  'despacho': '210',
  'vto': '2028-03-31',
  'cod_arti': 'B1131027',
  'desc_art': 'AMPICILINA +SULBAC. 10/10UG X 50 D.',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 15047,
  'partida': '2130628',
  'despacho': '213',
  'vto': '2028-06-30',
  'cod_arti': 'B1131427',
  'desc_art': 'CEFOTAXIMA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 15107,
  'partida': '2150928',
  'despacho': '215',
  'vto': '2028-09-30',
  'cod_arti': 'B1131427',
  'desc_art': 'CEFOTAXIMA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 15108,
  'partida': '2150930',
  'despacho': '215',
  'vto': '2030-09-30',
  'cod_arti': 'B0210105',
  'desc_art': 'EMB AGAR C/EOSINA Y AZUL DE METIL. x 100g',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 15128,
  'partida': '21671128',
  'despacho': '2167',
  'vto': '2028-11-12',
  'cod_arti': 'SANICOL 96%',
  'desc_art': 'ALCOHOL ETILICO 96% VOL 1L',
  'cod_dep': '01',
  'saldo': 19},
 {'xls_row': 15943,
  'partida': '2240831',
  'despacho': '224',
  'vto': '2031-08-31',
  'cod_arti': 'B0411184',
  'desc_art': 'COLUMBIA AGAR BASE 6 x 50ml',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 15955,
  'partida': '2250628',
  'despacho': '225',
  'vto': '2028-06-30',
  'cod_arti': 'B1130927',
  'desc_art': 'AMICACINA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 21},
 {'xls_row': 15956,
  'partida': '2250728',
  'despacho': '225',
  'vto': '2028-07-31',
  'cod_arti': 'B1131627',
  'desc_art': 'CEFTAZIDIMA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 13},
 {'xls_row': 16917,
  'partida': '2330429',
  'despacho': '233',
  'vto': '2029-04-30',
  'cod_arti': 'B1446182',
  'desc_art': 'ZIEHL NEELSEN EQ. X100ML',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 17998,
  'partida': '2470630',
  'despacho': '247',
  'vto': '2030-06-30',
  'cod_arti': 'B0212206',
  'desc_art': 'NUTRITIVO AGAR x 500 g',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 18523,
  'partida': '2507220730',
  'despacho': '250722',
  'vto': '2030-07-31',
  'cod_arti': 'KS-JL10',
  'desc_art': 'ANSA CALIBRADA 10UL ESTERIL X 20U',
  'cod_dep': '01',
  'saldo': 40},
 {'xls_row': 18693,
  'partida': '2509080935',
  'despacho': '250908',
  'vto': '2035-09-30',
  'cod_arti': 'KS-G03',
  'desc_art': 'PIPETA PASTEUR 3ML N/EST. (x500)',
  'cod_dep': '01',
  'saldo': 13},
 {'xls_row': 18694,
  'partida': '2509080935',
  'despacho': '250908',
  'vto': '2035-09-30',
  'cod_arti': 'ZKPE1000',
  'desc_art': 'TIPS AZUL S/CORONA X 500u.',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 18695,
  'partida': '2509080935',
  'despacho': '250908',
  'vto': '2035-09-30',
  'cod_arti': 'ZKPT10',
  'desc_art': 'TIPS BLANCOS 10ul X 1000u.',
  'cod_dep': '01',
  'saldo': 7},
 {'xls_row': 19523,
  'partida': '2606100631',
  'despacho': '260610',
  'vto': '2031-06-30',
  'cod_arti': 'RE-3865',
  'desc_art': 'PIPETA PASTEUR 3ML EST. x 500u.',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 19777,
  'partida': '2609702950',
  'despacho': '2909702950',
  'vto': '2028-03-30',
  'cod_arti': '1103153',
  'desc_art': 'ARTRITEST DIRECTO MAXI - 150 d',
  'cod_dep': '01',
  'saldo': 3},
 {'xls_row': 19834,
  'partida': '2611709090',
  'despacho': '26111709090',
  'vto': '2028-11-30',
  'cod_arti': '1521303',
  'desc_art': 'LDH-P UV AA -60 ml (3 x 20mL)',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 19836,
  'partida': '261190985',
  'despacho': '26119085',
  'vto': '2028-11-20',
  'cod_arti': 'RHEST00085',
  'desc_art': 'Anti E monoc. x5ml',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 19883,
  'partida': '26606688750',
  'despacho': '2606688750',
  'vto': '2027-11-30',
  'cod_arti': '1009648',
  'desc_art': 'FR látex Turb. AA(1x30mL+1x10mL)',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 19899,
  'partida': '2691028',
  'despacho': '269',
  'vto': '2028-10-31',
  'cod_arti': 'B1132027',
  'desc_art': 'CIPROFLOXACINA 5 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 5},
 {'xls_row': 19929,
  'partida': '2720728',
  'despacho': '272',
  'vto': '2028-07-31',
  'cod_arti': 'B1133227',
  'desc_art': 'NITROFURANTOINA 300 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 19944,
  'partida': '2731128',
  'despacho': '273',
  'vto': '2028-11-30',
  'cod_arti': 'B1133227',
  'desc_art': 'NITROFURANTOINA 300 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 5},
 {'xls_row': 19962,
  'partida': '2770128',
  'despacho': '277',
  'vto': '2028-01-31',
  'cod_arti': 'B1131227',
  'desc_art': 'CEFALOTINA 30 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 9},
 {'xls_row': 19973,
  'partida': '28022026',
  'despacho': '28022025',
  'vto': '2029-02-28',
  'cod_arti': 'PIPETA PAST.MAK',
  'desc_art': 'PIPETA PASTEUR 3ML',
  'cod_dep': '01',
  'saldo': 2296},
 {'xls_row': 20021,
  'partida': '2870628',
  'despacho': '287',
  'vto': '2028-06-30',
  'cod_arti': 'B1240227',
  'desc_art': 'OPTOQUINA x 50 D.',
  'cod_dep': '01',
  'saldo': 12},
 {'xls_row': 20076,
  'partida': '2970128',
  'despacho': '297',
  'vto': '2028-01-31',
  'cod_arti': 'B1131127',
  'desc_art': 'AMPICILINA 10 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 20238,
  'partida': '3050828',
  'despacho': '305',
  'vto': '2028-08-31',
  'cod_arti': 'B1132627',
  'desc_art': 'GENTAMICINA 10 µg x 50 D.',
  'cod_dep': '01',
  'saldo': 7},
 {'xls_row': 20710,
  'partida': '370825',
  'despacho': '170925',
  'vto': '2028-08-01',
  'cod_arti': 'RECOLECT. 500',
  'desc_art': 'RECOLECTOR ORINA 500ml EST.',
  'cod_dep': '01',
  'saldo': 4},
 {'xls_row': 21189,
  'partida': '4380628',
  'despacho': '438',
  'vto': '2028-06-30',
  'cod_arti': 'B0410284',
  'desc_art': 'TRIPTEINA SOYA AGAR 6X 50ml',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 21281,
  'partida': '4510228',
  'despacho': '451',
  'vto': '2028-02-29',
  'cod_arti': 'B1240427',
  'desc_art': 'BACITRACINA 0.04 U. x 50 D.',
  'cod_dep': '01',
  'saldo': 10},
 {'xls_row': 21320,
  'partida': '4560629',
  'despacho': '456',
  'vto': '2029-06-30',
  'cod_arti': 'B1446082',
  'desc_art': 'GRAM BRITANIA EQ. x 100 ml',
  'cod_dep': '01',
  'saldo': 6},
 {'xls_row': 21462,
  'partida': '4790731',
  'despacho': '479',
  'vto': '2031-07-30',
  'cod_arti': 'B0411984',
  'desc_art': 'CLDE MEDIO 6X 50ml',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 21487,
  'partida': '4821027',
  'despacho': '482',
  'vto': '2027-10-31',
  'cod_arti': 'B1240324',
  'desc_art': 'OXIDASA x 25 D.',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 21666,
  'partida': '5082026',
  'despacho': '5062026',
  'vto': '2031-04-30',
  'cod_arti': '2000161808',
  'desc_art': 'FORMOL 40% EST. C/MET 1L PURO',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 21717,
  'partida': '5180631',
  'despacho': '518',
  'vto': '2031-06-30',
  'cod_arti': 'B0214405',
  'desc_art': 'TIOGLICOLATO S/INDIC. X 100g',
  'cod_dep': '01',
  'saldo': 2},
 {'xls_row': 21838,
  'partida': '5540431',
  'despacho': '554',
  'vto': '2031-04-30',
  'cod_arti': 'B0415084',
  'desc_art': 'SABOURAUD GLUC. AGAR 6x50ml',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 21936,
  'partida': '5730531',
  'despacho': '573',
  'vto': '2031-05-31',
  'cod_arti': 'B1446562',
  'desc_art': 'VIOLETA DE GENCIANA P/5 LT. X 500ml',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 22428,
  'partida': '7000531',
  'despacho': '700',
  'vto': '2031-05-30',
  'cod_arti': 'B0213705',
  'desc_art': 'MUELLER-HINTON AGAR x 100g',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 22661,
  'partida': '78320260828',
  'despacho': '7832026',
  'vto': '2028-08-30',
  'cod_arti': '2000982308',
  'desc_art': 'ACIDO CLORHIDRICO SOL. 1N X LT',
  'cod_dep': '01',
  'saldo': 1},
 {'xls_row': 24459,
  'partida': 'O339/O477',
  'despacho': 'O399/O477',
  'vto': '2028-11-30',
  'cod_arti': 'PACKBOWIEKIMS',
  'desc_art': 'TEST PACK BOWIE & DICK X 50 HOJAS',
  'cod_dep': '01',
  'saldo': 2}]
__EOF_AUDIT__
cat > ~/tmp/revision_lotes_mal/scripts/01_entorno_stock_lot.py <<'__EOF_AUDIT__'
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
__EOF_AUDIT__
cat > ~/tmp/revision_lotes_mal/scripts/02_cruce_lotes_mal.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Cruce detallado de las 217 filas "Mal" del Excel contra Odoo (SOLO LECTURA)
from collections import Counter, defaultdict

h('02 - CRUCE DE FILAS "Mal" (Saldos de Partidas.xls) CONTRA ODOO (SOLO LECTURA)')

# Detectar duplicados y solapamientos dentro del Excel
mal_by_ad = defaultdict(list)
for r in MAL_ROWS:
    if r['despacho']:
        mal_by_ad[(r['cod_arti'], r['despacho'])].append(r)
dup_ad_in_mal = {k for k, v in mal_by_ad.items() if len(v) > 1}

bien_ad_set = set(BIEN_AD_PAIRS)
bien_art_set = set(BIEN_ARTICLES)

has_exp = has_field('stock.lot', 'expiration_date')
has_ref = has_field('stock.lot', 'ref')
has_active_lot = has_field('stock.lot', 'active')

Lot = env['stock.lot'].with_context(active_test=False)
Product = env['product.product'].with_context(active_test=False)
Quant = env['stock.quant']
MoveLine = env['stock.move.line']

# Cache de productos por default_code exacto y lowercase
all_codes = sorted({r['cod_arti'] for r in MAL_ROWS})
prods_exact = Product.search([('default_code', 'in', all_codes)])
prod_by_code = defaultdict(list)
for p in prods_exact:
    prod_by_code[p.default_code].append(p)

# Buscar faltantes case-insensitive
missing_codes = [c for c in all_codes if c not in prod_by_code]
prod_by_ci = defaultdict(list)
if missing_codes:
    for c in missing_codes:
        found = Product.search([('default_code', '=ilike', c)])
        for p in found:
            prod_by_ci[c.lower()].append(p)


def lot_info_dict(lot):
    quants = Quant.search([('lot_id', '=', lot.id), ('location_id.usage', '=', 'internal')])
    qty = sum(quants.mapped('quantity'))
    res = sum(quants.mapped('reserved_quantity'))
    locs = ', '.join('%s:%.2f' % (q.location_id.complete_name, q.quantity) for q in quants if q.quantity or q.reserved_quantity)
    ml_count = MoveLine.search_count([('lot_id', '=', lot.id)])
    return {
        'id': lot.id,
        'name': lot.name,
        'ref': lot.ref if has_ref else None,
        'exp': str(lot.expiration_date)[:10] if has_exp and lot.expiration_date else '',
        'qty': qty,
        'res': res,
        'locs': locs or '-',
        'ml': ml_count,
        'company': lot.company_id.name if lot.company_id else '',
        'active': lot.active if has_active_lot else True,
    }


def fmt_lot(info):
    if not info:
        return 'NINGUNO'
    return 'lot#%s name=%r ref=%r exp=%s qty=%.2f res=%.2f ml=%d [%s]%s' % (
        info['id'], info['name'], info['ref'], info['exp'] or '-',
        info['qty'], info['res'], info['ml'], info['locs'],
        ' (INACTIVO)' if not info['active'] else '',
    )


stats = Counter()
flags_stats = Counter()
details = []

for r in MAL_ROWS:
    cod = r['cod_arti']
    part = r['partida']
    desp = r['despacho']
    prods = prod_by_code.get(cod) or prod_by_ci.get(cod.lower()) or []
    flags = []
    if cod in bien_art_set:
        flags.append('ART_CON_BIEN_Y_MAL')
    if desp and (cod, desp) in bien_ad_set:
        flags.append('COLISION_DESP_CON_BIEN_EXCEL')
    if desp and (cod, desp) in dup_ad_in_mal:
        flags.append('DESP_DUPLICADO_EN_MAL_EXCEL')
    if not desp:
        flags.append('DESPACHO_VACIO_EXCEL')

    if not prods:
        status = 'PRODUCTO_NO_ENCONTRADO'
        stats[status] += 1
        for fl in flags:
            flags_stats[fl] += 1
        details.append((r, status, flags, None, None, None, []))
        continue

    if len(prods) > 1:
        flags.append('PRODUCTO_AMBIGUO(%d)' % len(prods))

    # Usar el/los productos encontrados (por lo general 1)
    p = prods[0]
    p_ids = [x.id for x in prods]
    if p.default_code != cod:
        flags.append('CODE_CASE_DIFF(%r)' % p.default_code)
    if not p.active:
        flags.append('PRODUCTO_ARCHIVADO')
    if p.tracking != 'lot':
        flags.append('TRACKING=%s' % p.tracking)

    lots_part = Lot.search([('product_id', 'in', p_ids), ('name', '=', part)])
    lots_desp = Lot.search([('product_id', 'in', p_ids), ('name', '=', desp)]) if desp else Lot
    lots_ref_part = Lot.search([('product_id', 'in', p_ids), ('ref', '=', part)]) if has_ref else Lot
    lots_ref_desp = Lot.search([('product_id', 'in', p_ids), ('ref', '=', desp)]) if (has_ref and desp) else Lot

    # Lote parecido (por si se cargó sin punto inicial)
    part_clean = part.lstrip('.')
    lots_fuzzy = Lot
    if not lots_part and part_clean and part_clean != part:
        lots_fuzzy = Lot.search([('product_id', 'in', p_ids), ('name', '=', part_clean)])

    if len(lots_part) > 1:
        flags.append('MULTI_LOTE_PARTIDA(%d)' % len(lots_part))
    if len(lots_desp) > 1:
        flags.append('MULTI_LOTE_DESPACHO(%d)' % len(lots_desp))

    info_part = lot_info_dict(lots_part[0]) if lots_part else None
    info_desp = lot_info_dict(lots_desp[0]) if lots_desp else None
    info_fuzzy = lot_info_dict(lots_fuzzy[0]) if lots_fuzzy else None

    if not desp:
        status = 'DESP_VACIO_LOTE_ENCONTRADO' if lots_part else 'DESP_VACIO_LOTE_NO_ENCONTRADO'
    elif lots_part and lots_desp:
        status = 'ENCONTRADO_PARTIDA_Y_COLISION_DESPACHO'
    elif lots_part:
        status = 'OK_PARA_CAMBIAR_PARTIDA_A_DESPACHO'
        if info_part['ref'] and info_part['ref'] != part:
            flags.append('REF_ACTUAL_DISTINTA(%r)' % info_part['ref'])
        if info_part['qty'] != r['saldo']:
            flags.append('SALDO_DIFF(xls=%s,odoo=%.2f)' % (r['saldo'], info_part['qty']))
    elif lots_desp:
        if has_ref and lots_desp[0].ref == part:
            status = 'YA_CORREGIDO_NAME_ES_DESP_Y_REF_ES_PART'
        else:
            status = 'SOLO_EXISTE_LOTE_CON_DESPACHO'
    elif lots_ref_part:
        status = 'ENCONTRADO_POR_REF_PARTIDA'
    elif lots_ref_desp:
        status = 'ENCONTRADO_POR_REF_DESPACHO'
    elif lots_fuzzy:
        status = 'ENCONTRADO_SIN_PUNTO_INICIAL'
    else:
        status = 'LOTE_NO_ENCONTRADO'

    if info_part and info_part['res']:
        flags.append('CON_RESERVA(%.2f)' % info_part['res'])
    if info_desp and info_desp['res']:
        flags.append('DESTINO_CON_RESERVA(%.2f)' % info_desp['res'])

    stats[status] += 1
    for fl in flags:
        flags_stats[fl.split('(')[0]] += 1

    alt_info = []
    if status == 'ENCONTRADO_POR_REF_PARTIDA':
        alt_info = [lot_info_dict(l) for l in lots_ref_part[:3]]
    elif status == 'ENCONTRADO_POR_REF_DESPACHO':
        alt_info = [lot_info_dict(l) for l in lots_ref_desp[:3]]
    elif status == 'ENCONTRADO_SIN_PUNTO_INICIAL' and info_fuzzy:
        alt_info = [info_fuzzy]

    details.append((r, status, flags, p, info_part, info_desp, alt_info))

sub('RESUMEN POR ESTADO (sobre 217 filas Mal)')
for k, v in sorted(stats.items(), key=lambda x: (-x[1], x[0])):
    print('  %-45s %4d' % (k, v))

sub('RESUMEN DE ALERTAS / FLAGS')
for k, v in sorted(flags_stats.items(), key=lambda x: (-x[1], x[0])):
    print('  %-45s %4d' % (k, v))

sub('CASOS CRÍTICOS: COLISIÓN, DUPLICADO, DESPACHO VACÍO, PRODUCTO/LOTE FALTANTE')
crit_statuses = {
    'ENCONTRADO_PARTIDA_Y_COLISION_DESPACHO',
    'DESP_VACIO_LOTE_ENCONTRADO',
    'DESP_VACIO_LOTE_NO_ENCONTRADO',
    'PRODUCTO_NO_ENCONTRADO',
    'LOTE_NO_ENCONTRADO',
    'SOLO_EXISTE_LOTE_CON_DESPACHO',
    'ENCONTRADO_SIN_PUNTO_INICIAL',
    'ENCONTRADO_POR_REF_PARTIDA',
    'ENCONTRADO_POR_REF_DESPACHO',
}
for r, status, flags, p, info_part, info_desp, alt_info in details:
    if status in crit_statuses or any(f.startswith(('COLISION_', 'DESP_DUPLICADO_', 'DESPACHO_VACIO_', 'PRODUCTO_AMBIGUO', 'MULTI_LOTE_')) for f in flags):
        print('\n[L%d] %s | %s' % (r['xls_row'], status, ', '.join(flags) if flags else '-'))
        print('  XLS : cod=%r part=%r desp=%r vto=%s saldo=%s desc=%r' % (
            r['cod_arti'], r['partida'], r['despacho'], r['vto'] or '-', r['saldo'], r['desc_art']))
        print('  PROD: %s' % ('id=%s code=%r name=%r tracking=%s' % (p.id, p.default_code, p.name, p.tracking) if p else 'NO ENCONTRADO'))
        if info_part:
            print('  LOTE_PART: %s' % fmt_lot(info_part))
        if info_desp:
            print('  LOTE_DESP: %s' % fmt_lot(info_desp))
        for a in alt_info:
            print('  LOTE_ALT : %s' % fmt_lot(a))

sub('DETALLE COMPLETO DE LAS 217 FILAS "Mal"')
for r, status, flags, p, info_part, info_desp, alt_info in details:
    print('[L%d] %-38s | cod=%-16s | part=%-18s -> desp=%-15s | xls_saldo=%-8s | flags=%s' % (
        r['xls_row'], status, r['cod_arti'], r['partida'], r['despacho'], r['saldo'], ','.join(flags) or '-'))
    if info_part:
        print('        PART: %s' % fmt_lot(info_part))
    if info_desp:
        print('        DESP: %s' % fmt_lot(info_desp))
    for a in alt_info:
        print('        ALT : %s' % fmt_lot(a))

env.cr.rollback()
__EOF_AUDIT__
cat > ~/tmp/revision_lotes_mal/scripts/03_otros_lotes_y_csv.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 03 - Verificar otros lotes en los 188 artículos Mal + exportar CSV detallado (SOLO LECTURA)
import csv
import os
from collections import defaultdict

h('03 - VERIFICACIÓN DE ARTÍCULOS CON "Bien" Y "Mal" + EXPORTACIÓN CSV (SOLO LECTURA)')

has_exp = has_field('stock.lot', 'expiration_date')
has_ref = has_field('stock.lot', 'ref')

Lot = env['stock.lot'].with_context(active_test=False)
Product = env['product.product'].with_context(active_test=False)
Quant = env['stock.quant']

# Mapear partidas y despachos esperados por COD_ARTI en MAL
mal_by_code = defaultdict(list)
for r in MAL_ROWS:
    mal_by_code[r['cod_arti']].append(r)

mal_codes = sorted(mal_by_code.keys())
prods = Product.search([('default_code', 'in', mal_codes)])
prod_map = {}
for p in prods:
    prod_map.setdefault(p.default_code, p)
# fallback case-insensitive
for c in mal_codes:
    if c not in prod_map:
        f = Product.search([('default_code', '=ilike', c)], limit=1)
        if f:
            prod_map[c] = f

sub('Artículos que aparecen en AMBAS categorías del Excel (Bien y Mal): %d' % len(set(mal_codes) & set(BIEN_ARTICLES)))
for cod in sorted(set(mal_codes) & set(BIEN_ARTICLES)):
    p = prod_map.get(cod)
    if not p:
        print('  %s -> PRODUCTO NO ENCONTRADO EN ODOO' % cod)
        continue
    mal_names = {r['partida'] for r in mal_by_code[cod]} | {r['despacho'] for r in mal_by_code[cod] if r['despacho']}
    quants = Quant.search([('product_id', '=', p.id), ('location_id.usage', '=', 'internal'), ('quantity', '!=', 0)])
    print('\n  ART %s (prod_id=%s) - %s' % (cod, p.id, p.name))
    print('    Quants internos con saldo != 0 (%d):' % len(quants))
    for q in quants.sorted(key=lambda x: (x.lot_id.name or '')):
        ln = q.lot_id.name if q.lot_id else '<SIN LOTE>'
        lr = (q.lot_id.ref if (q.lot_id and has_ref) else '') or ''
        tag = ' <-- EN LISTA MAL' if ln in mal_names else ' (NO está en MAL -> NO TOCAR)'
        print('      lot=%-22r ref=%-20r qty=%-10.2f res=%-8.2f loc=%s%s' % (
            ln, lr, q.quantity, q.reserved_quantity, q.location_id.complete_name, tag))

# Exportar CSV detallado en OUT_DIR (si está definido) o ~/tmp/revision_lotes_mal/
out_dir = os.environ.get('OUT_DIR') or os.path.expanduser('~/tmp/revision_lotes_mal')
os.makedirs(out_dir, exist_ok=True)
csv_path = os.path.join(out_dir, 'cruce_217_filas_mal.csv')

bien_ad_set = set(BIEN_AD_PAIRS)
bien_art_set = set(BIEN_ARTICLES)
mal_by_ad = defaultdict(list)
for r in MAL_ROWS:
    if r['despacho']:
        mal_by_ad[(r['cod_arti'], r['despacho'])].append(r)

fields_csv = [
    'xls_row', 'cod_arti', 'desc_art', 'xls_partida', 'xls_despacho', 'xls_vto', 'xls_saldo',
    'art_tiene_bien', 'colision_desp_bien_xls', 'desp_dup_mal_xls',
    'odoo_prod_id', 'odoo_default_code', 'odoo_tracking',
    'estado',
    'lot_part_id', 'lot_part_name', 'lot_part_ref', 'lot_part_exp', 'lot_part_qty', 'lot_part_res', 'lot_part_ml',
    'lot_desp_id', 'lot_desp_name', 'lot_desp_ref', 'lot_desp_exp', 'lot_desp_qty', 'lot_desp_res', 'lot_desp_ml',
]

def q_stats(lot):
    if not lot:
        return ('', '', '', '', '', '', '')
    qs = Quant.search([('lot_id', '=', lot.id), ('location_id.usage', '=', 'internal')])
    qty = sum(qs.mapped('quantity'))
    res = sum(qs.mapped('reserved_quantity'))
    ml = env['stock.move.line'].search_count([('lot_id', '=', lot.id)])
    exp = str(lot.expiration_date)[:10] if (has_exp and lot.expiration_date) else ''
    ref = lot.ref if has_ref else ''
    return (lot.id, lot.name, ref or '', exp, round(qty, 4), round(res, 4), ml)

with open(csv_path, 'w', newline='', encoding='utf-8-sig') as f:
    w = csv.writer(f, delimiter=';')
    w.writerow(fields_csv)
    for r in MAL_ROWS:
        cod = r['cod_arti']
        part = r['partida']
        desp = r['despacho']
        p = prod_map.get(cod)
        lp = Lot.search([('product_id', '=', p.id), ('name', '=', part)], limit=1) if p else Lot
        ld = Lot.search([('product_id', '=', p.id), ('name', '=', desp)], limit=1) if (p and desp) else Lot
        if not p:
            est = 'PRODUCTO_NO_ENCONTRADO'
        elif not desp:
            est = 'DESP_VACIO_LOTE_OK' if lp else 'DESP_VACIO_SIN_LOTE'
        elif lp and ld:
            est = 'COLISION_PART_Y_DESP'
        elif lp:
            est = 'OK_CAMBIAR'
        elif ld:
            est = 'YA_CORREGIDO' if (has_ref and ld.ref == part) else 'SOLO_EXISTE_DESP'
        else:
            est = 'LOTE_NO_ENCONTRADO'
        row = [
            r['xls_row'], cod, r['desc_art'], part, desp, r['vto'], r['saldo'],
            'SI' if cod in bien_art_set else 'NO',
            'SI' if (desp and (cod, desp) in bien_ad_set) else 'NO',
            'SI' if (desp and len(mal_by_ad[(cod, desp)]) > 1) else 'NO',
            p.id if p else '', p.default_code if p else '', p.tracking if p else '',
            est,
        ]
        row.extend(q_stats(lp))
        row.extend(q_stats(ld))
        w.writerow(row)

sub('CSV GENERADO')
print('  Archivo:', csv_path)
print('  Filas escritas (sin header):', len(MAL_ROWS))
env.cr.rollback()
__EOF_AUDIT__
chmod +x ~/tmp/revision_lotes_mal/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/revision_lotes_mal:'; ls -R ~/tmp/revision_lotes_mal | head -50

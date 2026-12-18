#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/delta_saldos_1712
mkdir -p ~/tmp/delta_saldos_1712/scripts && cd ~/tmp/delta_saldos_1712
cat > ~/tmp/delta_saldos_1712/run_all.sh <<'__EOF_AUDIT__'
#!/bin/bash
# Ejecuta todos los scripts scripts/[0-9]*.py con odoo-bin shell y genera un zip con los .txt resultantes.
# Uso:  bash ~/tmp/<tarea>/run_all.sh                 (usa $PGDATABASE o el odoo.conf del build)
#       DB=nombre_base bash ~/tmp/<tarea>/run_all.sh
#       LOG_PATTERN='afip|wsfe' bash ~/tmp/<tarea>/run_all.sh   (filtra ~/logs/odoo.log* con ese regex)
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

# NN - Scripts Python dentro de odoo-bin shell
for f in "$BASE"/scripts/[0-9]*.py; do
  [ -f "$f" ] || continue
  n="$(basename "$f" .py)"
  echo ">> Ejecutando $n ..."
  echo "exec(open('$BASE/scripts/_lib.py').read()); exec(open('$f').read())" \
    | odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/$n.txt" 2>&1
done

# 99 - Logs filtrados (opcional)
if [ -n "${LOG_PATTERN:-}" ]; then
  echo ">> Filtrando logs con /$LOG_PATTERN/ ..."
  {
    echo "### ls $HOME/logs"; ls -la "$HOME/logs" 2>&1
    for lf in "$HOME"/logs/odoo.log*; do
      [ -f "$lf" ] || continue
      echo; echo "########## $lf"
      case "$lf" in
        *.gz) zgrep -iE "$LOG_PATTERN" "$lf" | tail -n 3000 ;;
        *)    grep  -iE "$LOG_PATTERN" "$lf" | tail -n 3000 ;;
      esac
    done
  } > "$OUT/99_logs_odoo.txt" 2>&1
fi

# Zip con python (no depende del binario zip)
python3 -c "import shutil,sys; print(shutil.make_archive(sys.argv[1], 'zip', sys.argv[2], sys.argv[3]))" \
  "$BASE/${TASK}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos:"; ls -la "$OUT"
echo "Con errores:"; grep -l "Traceback\|!! ERROR" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${TS}.zip  (descargar desde pestaña Editor)"
__EOF_AUDIT__
cat > ~/tmp/delta_saldos_1712/scripts/_lib.py <<'__EOF_AUDIT__'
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
__EOF_AUDIT__
cat > ~/tmp/delta_saldos_1712/scripts/_delta_data.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Delta exacto entre corte 15/12 (cargado en MISC/26-27/12/0001 y 0002) y corte 17/12.
# PARTNERS: (cod, nombre, saldo_15_12, saldo_17_12, delta)
# LINES: (cod, nombre, etiqueta, fecha_vto, importe_delta, tipo_mov)
SUPPLIER_DELTA_PARTNERS = [
    ('BIOD00', 'BIODIAGNOSTICO S.A.', 0, -2641725.24, -2641725.24),
    ('CARMEL', 'ALTAMIRANO ROSANA MABEL', 0, -420475.0, -420475.0),
    ('DISDEN', 'CALAMANTE HORACIO RAMON Y CALAMANTE NORBERTO GERMAN', 0, -1457999.9, -1457999.9),
    ('IRAO00', 'IRAOLA Y CIA S.A.', -1766641.99, 0, 1766641.99),
    ('LABO00', 'LABORATORIOS BRITANIA S.A.', 146561.87, -2291962.1, -2438523.97),
    ('MEDI00', 'MEDICA-TEC S.R.L.', -3577200.89, 0, 3577200.89),
    ('SIST00', 'SISTEMAS ANALITICOS', -14033999.77, -14162886.08, -128886.31),
    ('VANROS', 'ERNESTO VAN ROSSUM Y CIA SRL', 0, -90198.49, -90198.49),
    ('WIEN00', 'WIENER LABORATORIOS S.A.I.C.', -471239055.01, -453409701.82, 17829353.19),
]
SUPPLIER_DELTA_LINES = [
    ('BIOD00', 'BIODIAGNOSTICO S.A.', 'ALTA FAC A0000300083681 | Emi 2026-12-17', '2027-01-16', -1981293.93, 'ALTA'),
    ('BIOD00', 'BIODIAGNOSTICO S.A.', 'ALTA FAC A0000300083682 | Emi 2026-12-17', '2027-01-16', -660431.31, 'ALTA'),
    ('CARMEL', 'ALTAMIRANO ROSANA MABEL', 'ALTA FAC A0000200000177 | Emi 2026-12-16', '2027-01-15', -420475.0, 'ALTA'),
    ('DISDEN', 'CALAMANTE HORACIO RAMON Y CALAMANTE NORBERTO GERMAN', 'ALTA FAC A0000900053382 | Emi 2026-12-14', '2027-01-13', -1457999.9, 'ALTA'),
    ('IRAO00', 'IRAOLA Y CIA S.A.', 'BAJA/Pago Tango FAC A0000400060414 | Emi 2026-12-15', '2027-01-14', 1766641.99, 'BAJA'),
    ('LABO00', 'LABORATORIOS BRITANIA S.A.', 'ALTA FAC A0000500120878 | Emi 2026-12-17', '2027-01-16', -2438523.97, 'ALTA'),
    ('MEDI00', 'MEDICA-TEC S.R.L.', 'BAJA/Pago Tango FAC A0001200030835 | Emi 2026-12-15', '2027-01-14', 2861961.42, 'BAJA'),
    ('MEDI00', 'MEDICA-TEC S.R.L.', 'BAJA/Pago Tango FAC A0001200030836 | Emi 2026-12-15', '2027-01-14', 332151.05, 'BAJA'),
    ('MEDI00', 'MEDICA-TEC S.R.L.', 'BAJA/Pago Tango FAC A0001200030837 | Emi 2026-12-15', '2027-01-14', 383088.42, 'BAJA'),
    ('SIST00', 'SISTEMAS ANALITICOS', 'ALTA FAC A0000400062598 | Emi 2026-12-15', '2027-01-14', -3177676.46, 'ALTA'),
    ('SIST00', 'SISTEMAS ANALITICOS', 'BAJA/Pago Tango FAC A0000400062110 | Emi 2026-11-17', '2026-12-17', 3048790.15, 'BAJA'),
    ('VANROS', 'ERNESTO VAN ROSSUM Y CIA SRL', 'ALTA FAC A0000600017520 | Emi 2026-12-17', '2027-01-16', -90198.49, 'ALTA'),
    ('WIEN00', 'WIENER LABORATORIOS S.A.I.C.', 'ALTA FAC A0020000115702 | Emi 2026-12-17', '2027-01-16', -1632582.89, 'ALTA'),
    ('WIEN00', 'WIENER LABORATORIOS S.A.I.C.', 'ALTA FAC A0020000115703 | Emi 2026-12-17', '2027-01-16', -11766444.59, 'ALTA'),
    ('WIEN00', 'WIENER LABORATORIOS S.A.I.C.', 'BAJA/Pago Tango FAC A0020000113242 | Emi 2026-09-10', '2026-10-10', 1170157.99, 'BAJA'),
    ('WIEN00', 'WIENER LABORATORIOS S.A.I.C.', 'BAJA/Pago Tango FAC A0020000113997 | Emi 2026-10-06', '2026-11-05', 1544298.59, 'BAJA'),
    ('WIEN00', 'WIENER LABORATORIOS S.A.I.C.', 'BAJA/Pago Tango FAC A0020000114083 | Emi 2026-10-08', '2026-11-07', 2000081.55, 'BAJA'),
    ('WIEN00', 'WIENER LABORATORIOS S.A.I.C.', 'BAJA/Pago Tango FAC A0020000114084 | Emi 2026-10-08', '2026-11-07', 16560548.62, 'BAJA'),
    ('WIEN00', 'WIENER LABORATORIOS S.A.I.C.', 'BAJA/Pago Tango FAC A0020000114085 | Emi 2026-10-08', '2026-11-07', 6255848.79, 'BAJA'),
    ('WIEN00', 'WIENER LABORATORIOS S.A.I.C.', 'BAJA/Pago Tango FAC A0020000114086 | Emi 2026-10-08', '2026-11-07', 3697445.13, 'BAJA'),
]
CUSTOMER_DELTA_PARTNERS = [
    ('AMTA00', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 5505492.96, 4264473.13, -1241019.83),
    ('ASOC09', 'ASOC. COOP. HOSP. Z. ESP. DR NOEL H SBARRA', 1114851.0, 0, -1114851.0),
    ('ASOC10', 'OBRA SOCIAL SERVICIOS SOCIALES BANCARIOS', 17567754.57, 5410390.9, -12157363.67),
    ('BASE00', 'HOSP.NAVAL BS.AS. "DR.PEDRO MALLO"', 0, 3029719.0, 3029719.0),
    ('BIOA02', 'BIOANALITICA HY 3699 S. A.', 1227549.38, 523959.32, -703590.06),
    ('BIOCIE', 'BIOCIEN SRL', 825156.25, 1835082.5, 1009926.25),
    ('CEMIC', 'CENTRO DE EDUCACION MEDICA E INVESTIGACIONES CLINICAS "NORBE', 134454.04, 935411.8, 800957.76),
    ('CLIN09', 'JESUS SALGUEIRO SAN MARTIN', 2669560.86, 4036175.68, 1366614.82),
    ('CLIN11', 'CLINICA BOEDO SOCIEDAD DE RESPONSABILIDAD LIMITADA', -4623.73, 510843.75, 515467.48),
    ('CLIN12', 'CLINICA DIM RIVADAVIA S.A.', 5327999.26, 5843560.99, 515561.73),
    ('CLIN22', 'CLINICA DEL NIÑO DE QUILMES S.A.', 2748667.64, 1382937.01, -1365730.63),
    ('CLIN35', 'CLIMO SA', 22815616.29, 26084355.01, 3268738.72),
    ('CLIN40', 'CLINICA COLON S R L', 0, -12207.47, -12207.47),
    ('COMTAN', 'COM.TAN S. A.', 0, 83157.6, 83157.6),
    ('DIAG00', 'DIAGNOSTICO INTEGRAL BIOQUIMICO S A', 5566615.08, 6423549.87, 856934.79),
    ('DIAG01', 'DIAGNOSTICO BELGRANO SRL', 1033688.82, -391.93, -1034080.75),
    ('DIAG02', 'DIAGNOSTICO BIOQUIMICO DEL OESTE S R L', 757676.57, 258510.2, -499166.37),
    ('DIAG04', 'PUCCI JORGE EDUARDO ROBERT', 5090509.81, 3618359.91, -1472149.9),
    ('DIAP00', 'EIRAS DIEGO FERNANDO', 2463533.81, 2364068.75, -99465.06),
    ('DOCTUS', 'DOCTUS DIAGNOSTICO S.R.L.', -17415.23, 7569466.21, 7586881.44),
    ('DROG02', 'DROGUERIA RIBERA DEL PARANA S.A.', 6447552.9, 0, -6447552.9),
    ('ESPA00', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 14258468.56, 14773281.64, 514813.08),
    ('FACU01', 'UNIVERSIDAD DE BUENOS AIRES (FACULTAD DE CS. VET.)', 387912.14, 567557.76, 179645.62),
    ('GERE00', 'GERENCIAMIENTO HOSPITALARIO S.A.', 2091936.16, 908556.16, -1183380.0),
    ('HOSP26', 'HOSPITAL ITALIANO DE LA PLATA ASOCIACIONDE SOCORROS MUTUOS Y', 24308446.0, 24303685.41, -4760.59),
    ('HOSP90', 'SOC. ITALIANA DE BENEFICENCIA EN BS. AS.', 14421906.4, 14549666.14, 127759.74),
    ('HOSP91', 'HOSPITAL ALEMAN ASOCIACION CIVIL', 1300845.7, 259524.7, -1041321.0),
    ('INST09', 'INST. MEDICO ARG. DE REHABILITACION S R L', 2081631.95, 0, -2081631.95),
    ('LABN00', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 1011622.98, 3789239.66, 2777616.68),
    ('LABO02', 'LABORATORIOS DRAS.SGARBI Y RISSO SOCIEDAD SIMPLE', 420133.31, 885296.06, 465162.75),
    ('LABO44', 'CIENTIFICA PARQUE CENTENARIO SRL', 1464211.25, 0, -1464211.25),
    ('LABO61', 'GRAMON MILLET  S.A.', 3509699.38, 0, -3509699.38),
    ('LABO62', 'ADROGUE IMAGENES S.R.L.', 6867929.02, 2508960.57, -4358968.45),
    ('LABO63', 'LABORATORIOS ROMI SA', 0, 345692.16, 345692.16),
    ('LUMA00', 'DROGUERIA LUMA S.A.', -3004689.33, 30990029.14, 33994718.47),
    ('MARP01', 'MARPAMA S.A.', 4922530.51, 5175734.38, 253203.87),
    ('MARZ00', 'ENTE DESCENTRALIZADO HOSP.A.MARZETTI', 1252652.44, 2505304.88, 1252652.44),
    ('MILI00', 'CONTADURIA GENERAL DEL EJERCITO', 35081947.0, 41610333.0, 6528386.0),
    ('MORGUE', 'CORTE SUPREMA DE JUSTICIA DE LA NACION', 0, 795977.42, 795977.42),
    ('MUNI01', 'MUNICIPALIDAD DE SAN ISIDRO', 154694187.0, 56197617.0, -98496570.0),
    ('MUNI15', 'MUNICIPALIDAD DE CAÑUELAS', 7974601.27, 9250984.81, 1276383.54),
    ('NAVA01', 'HOSP.NAVAL BS.AS. "DR.PEDRO MALLO"', 0, 7142110.0, 7142110.0),
    ('NEFROM', 'NEFROMAT S A', 972382.18, 179972.89, -792409.29),
    ('OSPA00', 'O.S.P.A.C.A.', 30538583.22, 30691816.77, 153233.55),
    ('OSPE00', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 266133468.91, 271813093.91, 5679625.0),
    ('PRES01', 'PRESTACIONES DE EXCELENCIA S.A.', 6769967.47, 2803074.25, -3966893.22),
    ('RGA', 'RGA CONSULAB SRL', 200764.08, 3127654.8, 2926890.72),
    ('ROSS00', 'ROSSI GUILLERMO', 6812814.57, 7663755.26, 850940.69),
    ('ROSS01', 'ENRIQUE MARTIN ROSSI S A', 1366001.35, 1275278.82, -90722.53),
    ('SABERN', 'SANATORIO BERNAL SOCIEDAD DE RESPONSABILIDAD LIMITADA', 561798.99, 965742.79, 403943.8),
    ('SANA20', 'SILVER CROSS AMERICA INC. S.A.', 4369655.62, 1056867.28, -3312788.34),
    ('SANA27', 'SANTAMARIA S.A.S', 12379181.3, 16207557.96, 3828376.66),
    ('SIST03', 'SISTEMA INTEGRADO DE SALUD PUBLICA', 6771996.0, 8841064.0, 2069068.0),
    ('UNIV03', 'UNIVERSIDAD DE BUENOS AIRES', 175731.51, 132360.56, -43370.95),
    ('VANROS', 'ERNESTO VAN ROSSUM Y CIA SRL', 346258.53, 0, -346258.53),
    ('VELI00', 'VELIBO SUPPLIES', 0, 267061.77, 267061.77),
    ('VETE00', 'KAWELL S.A.', 44564.3, 192231.42, 147667.12),
]
CUSTOMER_DELTA_LINES = [
    ('AMTA00', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 'ALTA FAC B0000200014018 | Emi 2026-12-16', '2027-02-14', 723724.3, 'ALTA'),
    ('AMTA00', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 'BAJA/Pago Tango FAC B0000200013876 | Emi 2026-11-12', '2027-01-11', -328230.0, 'BAJA'),
    ('AMTA00', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 'BAJA/Pago Tango FAC B0000200013881 | Emi 2026-11-12', '2027-01-11', -87281.99, 'BAJA'),
    ('AMTA00', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 'BAJA/Pago Tango FAC B0000200013908 | Emi 2026-11-18', '2027-01-17', -350999.83, 'BAJA'),
    ('AMTA00', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 'BAJA/Pago Tango FAC B0000200013909 | Emi 2026-11-18', '2027-01-17', -761834.33, 'BAJA'),
    ('AMTA00', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 'BAJA/Pago Tango FAC B0000200013930 | Emi 2026-11-24', '2027-01-23', -436397.98, 'BAJA'),
    ('ASOC09', 'ASOC. COOP. HOSP. Z. ESP. DR NOEL H SBARRA', 'BAJA/Pago Tango FAC B0000200013994 | Emi 2026-12-11', '2026-12-12', -1114851.0, 'BAJA'),
    ('ASOC10', 'OBRA SOCIAL SERVICIOS SOCIALES BANCARIOS', 'BAJA/Pago Tango FAC B0000200013544 | Emi 2026-09-11', '2026-10-11', -6950910.81, 'BAJA'),
    ('ASOC10', 'OBRA SOCIAL SERVICIOS SOCIALES BANCARIOS', 'BAJA/Pago Tango FAC B0000200013566 | Emi 2026-09-16', '2026-10-16', -445998.26, 'BAJA'),
    ('ASOC10', 'OBRA SOCIAL SERVICIOS SOCIALES BANCARIOS', 'BAJA/Pago Tango FAC B0000200013582 | Emi 2026-09-18', '2026-10-18', -350402.69, 'BAJA'),
    ('ASOC10', 'OBRA SOCIAL SERVICIOS SOCIALES BANCARIOS', 'BAJA/Pago Tango FAC B0000200013585 | Emi 2026-09-18', '2026-10-18', -27467.0, 'BAJA'),
    ('ASOC10', 'OBRA SOCIAL SERVICIOS SOCIALES BANCARIOS', 'BAJA/Pago Tango FAC B0000200013604 | Emi 2026-09-23', '2026-10-23', -141205.79, 'BAJA'),
    ('ASOC10', 'OBRA SOCIAL SERVICIOS SOCIALES BANCARIOS', 'BAJA/Pago Tango FAC B0000200013616 | Emi 2026-09-25', '2026-10-25', -632511.14, 'BAJA'),
    ('ASOC10', 'OBRA SOCIAL SERVICIOS SOCIALES BANCARIOS', 'BAJA/Pago Tango FAC B0000200013724 | Emi 2026-10-16', '2026-11-15', -2196820.53, 'BAJA'),
    ('ASOC10', 'OBRA SOCIAL SERVICIOS SOCIALES BANCARIOS', 'BAJA/Pago Tango FAC B0000200013745 | Emi 2026-10-19', '2026-11-18', -1412047.45, 'BAJA'),
    ('BASE00', 'HOSP.NAVAL BS.AS. "DR.PEDRO MALLO"', 'ALTA FAC B0000200014019 | Emi 2026-12-17', '2026-12-18', 3029719.0, 'ALTA'),
    ('BIOA02', 'BIOANALITICA HY 3699 S. A.', 'BAJA/Pago Tango FAC A0000200033733 | Emi 2026-11-04', '2026-12-19', -703590.06, 'BAJA'),
    ('BIOCIE', 'BIOCIEN SRL', 'ALTA FAC A0000200034242 | Emi 2026-12-16', '2027-02-14', 1009926.25, 'ALTA'),
    ('CEMIC', 'CENTRO DE EDUCACION MEDICA E INVESTIGACIONES CLINICAS "NORBE', 'ALTA FAC A0000200034236 | Emi 2026-12-16', '2027-03-16', 800957.76, 'ALTA'),
    ('CLIN09', 'JESUS SALGUEIRO SAN MARTIN', 'ALTA FAC A0000200034262 | Emi 2026-12-17', '2027-01-31', 1366614.82, 'ALTA'),
    ('CLIN11', 'CLINICA BOEDO SOCIEDAD DE RESPONSABILIDAD LIMITADA', 'ALTA FAC A0000200034264 | Emi 2026-12-17', '2026-12-18', 550573.75, 'ALTA'),
    ('CLIN11', 'CLINICA BOEDO SOCIEDAD DE RESPONSABILIDAD LIMITADA', 'BAJA/Pago Tango FAC A0000200034173 | Emi 2026-12-10', '2026-12-11', -35106.27, 'BAJA'),
    ('CLIN12', 'CLINICA DIM RIVADAVIA S.A.', 'ALTA FAC A0000200034230 | Emi 2026-12-15', '2027-02-13', 354278.63, 'ALTA'),
    ('CLIN12', 'CLINICA DIM RIVADAVIA S.A.', 'ALTA FAC A0000200034251 | Emi 2026-12-17', '2027-02-15', 161283.1, 'ALTA'),
    ('CLIN22', 'CLINICA DEL NIÑO DE QUILMES S.A.', 'BAJA/Pago Tango FAC A0000200033906 | Emi 2026-11-18', '2026-12-18', -151781.5, 'BAJA'),
    ('CLIN22', 'CLINICA DEL NIÑO DE QUILMES S.A.', 'BAJA/Pago Tango FAC A0000200033936 | Emi 2026-11-20', '2026-12-20', -718195.43, 'BAJA'),
    ('CLIN22', 'CLINICA DEL NIÑO DE QUILMES S.A.', 'BAJA/Pago Tango FAC A0000200033960 | Emi 2026-11-24', '2026-12-24', -495753.7, 'BAJA'),
    ('CLIN35', 'CLIMO SA', 'ALTA FAC A0000200034231 | Emi 2026-12-15', '2027-02-13', 5977308.56, 'ALTA'),
    ('CLIN35', 'CLIMO SA', 'ALTA FAC A0000200034232 | Emi 2026-12-15', '2027-02-13', 7167461.05, 'ALTA'),
    ('CLIN35', 'CLIMO SA', 'BAJA/Pago Tango FAC A0000200033309 | Emi 2026-10-05', '2026-12-04', -3902520.55, 'BAJA'),
    ('CLIN35', 'CLIMO SA', 'BAJA/Pago Tango FAC A0000200033310 | Emi 2026-10-05', '2026-12-04', -5098253.77, 'BAJA'),
    ('CLIN35', 'CLIMO SA', 'BAJA/Pago Tango FAC A0000200033321 | Emi 2026-10-05', '2026-12-04', -224803.99, 'BAJA'),
    ('CLIN35', 'CLIMO SA', 'BAJA/Pago Tango FAC A0000200033322 | Emi 2026-10-05', '2026-12-04', -378532.44, 'BAJA'),
    ('CLIN35', 'CLIMO SA', 'BAJA/Pago Tango FAC A0000200033403 | Emi 2026-10-13', '2026-12-12', -111101.76, 'BAJA'),
    ('CLIN35', 'CLIMO SA', 'BAJA/Pago Tango FAC A0000200033545 | Emi 2026-10-22', '2026-12-21', -160818.38, 'BAJA'),
    ('CLIN40', 'CLINICA COLON S R L', 'ALTA NCS A0000200003000 | Emi 2026-12-17', '2026-12-17', -12207.47, 'ALTA'),
    ('COMTAN', 'COM.TAN S. A.', 'ALTA FAC A0000200034254 | Emi 2026-12-17', '2027-01-16', 83157.6, 'ALTA'),
    ('DIAG00', 'DIAGNOSTICO INTEGRAL BIOQUIMICO S A', 'ALTA FAC A0000200034235 | Emi 2026-12-16', '2027-01-30', 815327.64, 'ALTA'),
    ('DIAG00', 'DIAGNOSTICO INTEGRAL BIOQUIMICO S A', 'ALTA FAC A0000200034261 | Emi 2026-12-17', '2027-01-31', 41607.15, 'ALTA'),
    ('DIAG01', 'DIAGNOSTICO BELGRANO SRL', 'BAJA/Pago Tango FAC A0000200034180 | Emi 2026-12-11', '2027-01-10', -39709.78, 'BAJA'),
    ('DIAG01', 'DIAGNOSTICO BELGRANO SRL', 'BAJA/Pago Tango FAC A0000200034185 | Emi 2026-12-11', '2027-01-10', -994370.97, 'BAJA'),
    ('DIAG02', 'DIAGNOSTICO BIOQUIMICO DEL OESTE S R L', 'BAJA/Pago Tango FAC A0000200033609 | Emi 2026-10-27', '2026-11-26', -499166.37, 'BAJA'),
    ('DIAG04', 'PUCCI JORGE EDUARDO ROBERT', 'ALTA FAC A0000200034260 | Emi 2026-12-17', '2027-02-15', 314409.75, 'ALTA'),
    ('DIAG04', 'PUCCI JORGE EDUARDO ROBERT', 'AJUSTE FAC A0000200033126 (Neto c/ REC A0000100007841) | Emi 2026-09-22', '2026-11-21', -371712.0, 'AJUSTE'),
    ('DIAG04', 'PUCCI JORGE EDUARDO ROBERT', 'AJUSTE FAC A0000200033127 (Neto c/ REC A0000100007841) | Emi 2026-09-22', '2026-11-21', -697711.48, 'AJUSTE'),
    ('DIAG04', 'PUCCI JORGE EDUARDO ROBERT', 'BAJA/Pago Tango FAC A0000200033057 | Emi 2026-09-16', '2026-11-15', -379392.0, 'BAJA'),
    ('DIAG04', 'PUCCI JORGE EDUARDO ROBERT', 'BAJA/Pago Tango FAC A0000200033058 | Emi 2026-09-16', '2026-11-15', -337744.17, 'BAJA'),
    ('DIAP00', 'EIRAS DIEGO FERNANDO', 'ALTA FAC A0000200034238 | Emi 2026-12-16', '2027-01-15', 851960.03, 'ALTA'),
    ('DIAP00', 'EIRAS DIEGO FERNANDO', 'BAJA/Pago Tango FAC A0000200033903 | Emi 2026-11-18', '2026-12-18', -951425.09, 'BAJA'),
    ('DOCTUS', 'DOCTUS DIAGNOSTICO S.R.L.', 'ALTA FAC A0000200034239 | Emi 2026-12-16', '2027-02-14', 7586881.44, 'ALTA'),
    ('DROG02', 'DROGUERIA RIBERA DEL PARANA S.A.', 'BAJA/Pago Tango FAC A0000200033218 | Emi 2026-09-28', '2026-10-28', -3803107.18, 'BAJA'),
    ('DROG02', 'DROGUERIA RIBERA DEL PARANA S.A.', 'BAJA/Pago Tango FAC A0000200033272 | Emi 2026-10-01', '2026-10-31', -1716470.67, 'BAJA'),
    ('DROG02', 'DROGUERIA RIBERA DEL PARANA S.A.', 'BAJA/Pago Tango FAC A0000200033295 | Emi 2026-10-02', '2026-11-01', -1345391.17, 'BAJA'),
    ('DROG02', 'DROGUERIA RIBERA DEL PARANA S.A.', 'BAJA/Pago Tango REC A0000100013094 | Emi 2024-02-07', '2024-02-07', 26966.06, 'BAJA'),
    ('DROG02', 'DROGUERIA RIBERA DEL PARANA S.A.', 'BAJA/Pago Tango N/C A0000200002681 | Emi 2025-11-13', '2025-11-13', 390450.06, 'BAJA'),
    ('ESPA00', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'ALTA FAC A0000200034234 | Emi 2026-12-15', '2027-02-13', 439829.2, 'ALTA'),
    ('ESPA00', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'ALTA FAC A0000200034240 | Emi 2026-12-16', '2027-02-14', 206803.22, 'ALTA'),
    ('ESPA00', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'ALTA FAC A0000200034241 | Emi 2026-12-16', '2027-02-14', 540274.22, 'ALTA'),
    ('ESPA00', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'BAJA/Pago Tango FAC A0000200032924 | Emi 2026-09-08', '2026-11-07', -129245.07, 'BAJA'),
    ('ESPA00', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'BAJA/Pago Tango FAC A0000200032932 | Emi 2026-09-08', '2026-11-07', -60586.02, 'BAJA'),
    ('ESPA00', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'BAJA/Pago Tango FAC A0000200033246 | Emi 2026-09-29', '2026-11-28', -133414.15, 'BAJA'),
    ('ESPA00', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'BAJA/Pago Tango FAC A0000200033247 | Emi 2026-09-29', '2026-11-28', -245085.75, 'BAJA'),
    ('ESPA00', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'BAJA/Pago Tango FAC A0000200033248 | Emi 2026-09-29', '2026-11-28', -97038.13, 'BAJA'),
    ('ESPA00', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'BAJA/Pago Tango FAC A0000200033249 | Emi 2026-09-29', '2026-11-28', -6724.44, 'BAJA'),
    ('FACU01', 'UNIVERSIDAD DE BUENOS AIRES (FACULTAD DE CS. VET.)', 'ALTA FAC B0000200014016 | Emi 2026-12-16', '2027-01-15', 337910.67, 'ALTA'),
    ('FACU01', 'UNIVERSIDAD DE BUENOS AIRES (FACULTAD DE CS. VET.)', 'BAJA/Pago Tango FAC B0000200013878 | Emi 2026-11-12', '2026-12-12', -158265.05, 'BAJA'),
    ('GERE00', 'GERENCIAMIENTO HOSPITALARIO S.A.', 'BAJA/Pago Tango FAC A0000200034022 | Emi 2026-11-30', '2027-02-28', -1183380.0, 'BAJA'),
    ('HOSP26', 'HOSPITAL ITALIANO DE LA PLATA ASOCIACIONDE SOCORROS MUTUOS Y', 'ALTA FAC A0000200034247 | Emi 2026-12-16', '2027-01-15', 429750.41, 'ALTA'),
    ('HOSP26', 'HOSPITAL ITALIANO DE LA PLATA ASOCIACIONDE SOCORROS MUTUOS Y', 'AJUSTE FAC A0000200033630 (Neto c/ NCS A0000200002999) | Emi 2026-10-29', '2026-11-28', -434511.0, 'AJUSTE'),
    ('HOSP90', 'SOC. ITALIANA DE BENEFICENCIA EN BS. AS.', 'ALTA FAC A0000200034250 | Emi 2026-12-17', '2027-01-16', 127759.74, 'ALTA'),
    ('HOSP91', 'HOSPITAL ALEMAN ASOCIACION CIVIL', 'BAJA/Pago Tango FAC A0000200033855 | Emi 2026-11-16', '2026-12-16', -1041321.0, 'BAJA'),
    ('INST09', 'INST. MEDICO ARG. DE REHABILITACION S R L', 'BAJA/Pago Tango FAC A0000200033978 | Emi 2026-11-25', '2026-12-25', -380852.69, 'BAJA'),
    ('INST09', 'INST. MEDICO ARG. DE REHABILITACION S R L', 'BAJA/Pago Tango FAC A0000200034161 | Emi 2026-12-10', '2027-01-09', -198976.43, 'BAJA'),
    ('INST09', 'INST. MEDICO ARG. DE REHABILITACION S R L', 'BAJA/Pago Tango FAC A0000200034227 | Emi 2026-12-15', '2027-01-14', -574007.88, 'BAJA'),
    ('INST09', 'INST. MEDICO ARG. DE REHABILITACION S R L', 'BAJA/Pago Tango FAC A0000200033748 | Emi 2026-11-04', '2026-12-04', -927794.95, 'BAJA'),
    ('LABN00', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 'ALTA FAC A0000200034263 | Emi 2026-12-17', '2027-02-15', 2777616.68, 'ALTA'),
    ('LABO02', 'LABORATORIOS DRAS.SGARBI Y RISSO SOCIEDAD SIMPLE', 'ALTA FAC A0000200034246 | Emi 2026-12-16', '2027-01-15', 465162.75, 'ALTA'),
    ('LABO44', 'CIENTIFICA PARQUE CENTENARIO SRL', 'BAJA/Pago Tango FAC A0000200034088 | Emi 2026-12-03', '2026-12-04', -508892.37, 'BAJA'),
    ('LABO44', 'CIENTIFICA PARQUE CENTENARIO SRL', 'BAJA/Pago Tango FAC A0000200034119 | Emi 2026-12-04', '2026-12-05', -955318.88, 'BAJA'),
    ('LABO61', 'GRAMON MILLET  S.A.', 'BAJA/Pago Tango FAC A0000200033802 | Emi 2026-11-10', '2026-12-10', -3509699.38, 'BAJA'),
    ('LABO62', 'ADROGUE IMAGENES S.R.L.', 'ALTA FAC A0000200034228 | Emi 2026-12-15', '2027-01-14', 354278.63, 'ALTA'),
    ('LABO62', 'ADROGUE IMAGENES S.R.L.', 'ALTA FAC A0000200034255 | Emi 2026-12-17', '2027-02-15', 229265.4, 'ALTA'),
    ('LABO62', 'ADROGUE IMAGENES S.R.L.', 'BAJA/Pago Tango FAC A0000200033670 | Emi 2026-11-02', '2026-12-02', -4497669.5, 'BAJA'),
    ('LABO62', 'ADROGUE IMAGENES S.R.L.', 'BAJA/Pago Tango FAC A0000200033691 | Emi 2026-11-02', '2026-12-02', -444842.98, 'BAJA'),
    ('LABO63', 'LABORATORIOS ROMI SA', 'ALTA FAC A0000200034259 | Emi 2026-12-17', '2027-01-16', 345692.16, 'ALTA'),
    ('LUMA00', 'DROGUERIA LUMA S.A.', 'ALTA FAC A0000200034248 | Emi 2026-12-17', '2027-01-16', 4655044.19, 'ALTA'),
    ('LUMA00', 'DROGUERIA LUMA S.A.', 'ALTA FAC A0000200034245 (Neto c/ REC A0000100007839) | Emi 2026-12-16', '2027-01-15', 29339674.28, 'ALTA'),
    ('MARP01', 'MARPAMA S.A.', 'ALTA FAC A0000200034233 | Emi 2026-12-15', '2027-02-13', 135998.43, 'ALTA'),
    ('MARP01', 'MARPAMA S.A.', 'ALTA FAC A0000200034258 | Emi 2026-12-17', '2027-02-15', 117205.44, 'ALTA'),
    ('MARZ00', 'ENTE DESCENTRALIZADO HOSP.A.MARZETTI', 'ALTA FAC B0000200014017 | Emi 2026-12-16', '2027-01-15', 1252652.44, 'ALTA'),
    ('MILI00', 'CONTADURIA GENERAL DEL EJERCITO', 'ALTA FAC B0000200014012 | Emi 2026-12-16', '2026-12-17', 5251099.0, 'ALTA'),
    ('MILI00', 'CONTADURIA GENERAL DEL EJERCITO', 'ALTA FAC B0000200014013 | Emi 2026-12-16', '2026-12-17', 108364.0, 'ALTA'),
    ('MILI00', 'CONTADURIA GENERAL DEL EJERCITO', 'ALTA FAC B0000200014029 | Emi 2026-12-17', '2026-12-18', 1168923.0, 'ALTA'),
    ('MORGUE', 'CORTE SUPREMA DE JUSTICIA DE LA NACION', 'ALTA FAC B0000200014014 | Emi 2026-12-16', '2026-12-26', 363888.42, 'ALTA'),
    ('MORGUE', 'CORTE SUPREMA DE JUSTICIA DE LA NACION', 'ALTA FAC B0000200014015 | Emi 2026-12-16', '2026-12-26', 432089.0, 'ALTA'),
    ('MUNI01', 'MUNICIPALIDAD DE SAN ISIDRO', 'BAJA/Pago Tango FAC B0000200013734 | Emi 2026-10-19', '2026-11-18', -24898440.0, 'BAJA'),
    ('MUNI01', 'MUNICIPALIDAD DE SAN ISIDRO', 'BAJA/Pago Tango FAC B0000200013735 | Emi 2026-10-19', '2026-11-18', -32012280.0, 'BAJA'),
    ('MUNI01', 'MUNICIPALIDAD DE SAN ISIDRO', 'BAJA/Pago Tango FAC B0000200013855 | Emi 2026-11-05', '2026-12-05', -16687410.0, 'BAJA'),
    ('MUNI01', 'MUNICIPALIDAD DE SAN ISIDRO', 'BAJA/Pago Tango FAC B0000200013856 | Emi 2026-11-05', '2026-12-05', -24898440.0, 'BAJA'),
    ('MUNI15', 'MUNICIPALIDAD DE CAÑUELAS', 'ALTA FAC B0000200014027 | Emi 2026-12-17', '2027-01-16', 1276383.54, 'ALTA'),
    ('NAVA01', 'HOSP.NAVAL BS.AS. "DR.PEDRO MALLO"', 'ALTA FAC B0000200014020 | Emi 2026-12-17', '2026-12-18', 3359740.0, 'ALTA'),
    ('NAVA01', 'HOSP.NAVAL BS.AS. "DR.PEDRO MALLO"', 'ALTA FAC B0000200014021 | Emi 2026-12-17', '2026-12-18', 3782370.0, 'ALTA'),
    ('NEFROM', 'NEFROMAT S A', 'ALTA FAC B0000200014025 | Emi 2026-12-17', '2027-01-16', 179972.89, 'ALTA'),
    ('NEFROM', 'NEFROMAT S A', 'BAJA/Pago Tango FAC B0000200013926 | Emi 2026-11-24', '2026-12-24', -972382.18, 'BAJA'),
    ('OSPA00', 'O.S.P.A.C.A.', 'ALTA FAC B0000200014024 | Emi 2026-12-17', '2027-02-15', 153233.55, 'ALTA'),
    ('OSPE00', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 'ALTA FAC B0000200014022 | Emi 2026-12-17', '2027-01-16', 235180.0, 'ALTA'),
    ('OSPE00', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 'ALTA FAC B0000200014023 | Emi 2026-12-17', '2027-01-16', 1862160.0, 'ALTA'),
    ('OSPE00', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 'ALTA FAC B0000200014026 | Emi 2026-12-17', '2027-01-16', 3602285.0, 'ALTA'),
    ('OSPE00', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 'ALTA N/C B0000200001765 | Emi 2026-12-17', '2026-12-17', -20000.0, 'ALTA'),
    ('PRES01', 'PRESTACIONES DE EXCELENCIA S.A.', 'BAJA/Pago Tango FAC A0000200033411 | Emi 2026-10-13', '2026-12-12', -2184963.25, 'BAJA'),
    ('PRES01', 'PRESTACIONES DE EXCELENCIA S.A.', 'BAJA/Pago Tango FAC A0000200033714 | Emi 2026-11-03', '2027-01-02', -1781929.97, 'BAJA'),
    ('RGA', 'RGA CONSULAB SRL', 'ALTA FAC A0000200034253 | Emi 2026-12-17', '2027-01-16', 2926890.72, 'ALTA'),
    ('ROSS00', 'ROSSI GUILLERMO', 'ALTA FAC A0000200034256 | Emi 2026-12-17', '2027-02-15', 850940.69, 'ALTA'),
    ('ROSS01', 'ENRIQUE MARTIN ROSSI S A', 'BAJA/Pago Tango FAC A0000200033479 | Emi 2026-10-16', '2026-12-15', -90722.53, 'BAJA'),
    ('SABERN', 'SANATORIO BERNAL SOCIEDAD DE RESPONSABILIDAD LIMITADA', 'ALTA FAC A0000200034243 | Emi 2026-12-16', '2027-02-14', 403943.8, 'ALTA'),
    ('SANA20', 'SILVER CROSS AMERICA INC. S.A.', 'ALTA FAC A0000200034249 | Emi 2026-12-17', '2026-12-18', 1062341.28, 'ALTA'),
    ('SANA20', 'SILVER CROSS AMERICA INC. S.A.', 'BAJA/Pago Tango FAC A0000200034181 | Emi 2026-12-11', '2026-12-12', -4375129.62, 'BAJA'),
    ('SANA27', 'SANTAMARIA S.A.S', 'ALTA FAC A0000200034229 | Emi 2026-12-15', '2027-01-14', 3828376.66, 'ALTA'),
    ('SIST03', 'SISTEMA INTEGRADO DE SALUD PUBLICA', 'ALTA FAC B0000200014028 | Emi 2026-12-17', '2027-02-15', 2069068.0, 'ALTA'),
    ('UNIV03', 'UNIVERSIDAD DE BUENOS AIRES', 'BAJA/Pago Tango FAC B0000200013993 | Emi 2026-12-11', '2026-12-12', -43370.95, 'BAJA'),
    ('VANROS', 'ERNESTO VAN ROSSUM Y CIA SRL', 'BAJA/Pago Tango FAC A0000200034190 | Emi 2026-12-11', '2027-01-10', -346258.53, 'BAJA'),
    ('VELI00', 'VELIBO SUPPLIES', 'ALTA FAC A0000200034257 | Emi 2026-12-17', '2027-01-16', 267061.77, 'ALTA'),
    ('VETE00', 'KAWELL S.A.', 'ALTA FAC A0000200034252 | Emi 2026-12-17', '2027-01-16', 262012.12, 'ALTA'),
    ('VETE00', 'KAWELL S.A.', 'BAJA/Pago Tango FAC A0000200033862 | Emi 2026-11-16', '2026-12-16', -114345.0, 'BAJA'),
]
__EOF_AUDIT__
cat > ~/tmp/delta_saldos_1712/scripts/01_auditar_delta_1712.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Auditoría de partners nuevos y movimientos de hoy en Odoo para el delta 15/12 -> 17/12 (solo lectura)
import os
import re

company = get_company()
h('01 - AUDITORÍA DELTA 15/12 -> 17/12 EN PRODUCCIÓN (%s)' % company.name)

data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_delta_data.py'),
    os.path.expanduser('~/tmp/delta_saldos_1712/scripts/_delta_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
if not data_file:
    raise RuntimeError('No se encontró scripts/_delta_data.py')
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

def norm(s):
    s = (s or '').upper().strip()
    s = re.sub(r'[.,]+', ' ', s)
    return re.sub(r'\s+', ' ', s)

Partner = env['res.partner'].with_company(company).with_context(active_test=False)
all_p = Partner.search(['|', ('company_id', '=', False), ('company_id', '=', company.id)])
by_ref = {}
by_name = {}
for p in all_p:
    if p.ref:
        by_ref.setdefault(p.ref.strip().upper(), []).append(p)
    nn = norm(p.name)
    if nn:
        by_name.setdefault(nn, []).append(p)

def check_partners(label, plist):
    sub('%s (%s partners con cambios)' % (label, len(plist)))
    matched = {}
    missing = []
    multi = []
    for cod, nom, so, sn, delta in plist:
        ms = by_ref.get(cod.upper(), [])
        via = 'ref'
        if not ms:
            ms = by_name.get(norm(nom), [])
            via = 'name'
        if len(ms) == 1:
            matched[cod] = (ms[0], via, so, sn, delta)
            if via == 'name':
                print('  [MATCH NOMBRE] %-8s %-40s -> id=%s ref=%r' % (cod, nom[:40], ms[0].id, ms[0].ref))
        elif len(ms) > 1:
            multi.append((cod, nom, [(m.id, m.ref, m.name) for m in ms]))
        else:
            missing.append((cod, nom, so, sn, delta))
    print('  Matcheados: %s | Faltantes (a crear): %s | Duplicados: %s' % (len(matched), len(missing), len(multi)))
    for m in missing:
        print('  [FALTA CREAR] %-8s %-45s viejo=%12.2f nuevo=%12.2f delta=%12.2f' % m)
    for d in multi:
        print('  [DUPLICADO]   %s %s -> %s' % d)
    return matched

sup_m = check_partners('PROVEEDORES DELTA', SUPPLIER_DELTA_PARTNERS)
cus_m = check_partners('CLIENTES DELTA', CUSTOMER_DELTA_PARTNERS)

sub('Verificación de colisiones: actividad en Odoo hoy sobre partners del delta')
Move = env['account.move'].with_company(company)
Pay = env['account.payment'].with_company(company)
Aml = env['account.move.line'].with_company(company)

ap_moves = Move.search([
    ('company_id', '=', company.id),
    ('ref', 'in', ['APERTURA-CLIENTES-DIM37', 'APERTURA-PROVEEDORES-DIM37']),
    ('state', '=', 'posted'),
])

delta_pids = {v[0].id for v in sup_m.values()} | {v[0].id for v in cus_m.values()}

# 1. Líneas de apertura ya conciliadas en esos partners
rec_lines = Aml.search([
    ('move_id', 'in', ap_moves.ids),
    ('partner_id', 'in', list(delta_pids)),
    '|', ('reconciled', '=', True), ('amount_residual', '!=', 0),
])
changed_res = [l for l in rec_lines if abs(l.amount_residual - l.balance) >= 0.01 or l.reconciled]
print('  Líneas de MISC/0001-0002 ya conciliadas (parcial/total) en partners del delta: %s' % len(changed_res))
for l in changed_res:
    print('    [pid=%s] %s | %s | balance=%.2f residual=%.2f rec=%s' % (
        l.partner_id.id, l.partner_id.name[:35], l.name[:40], l.balance, l.amount_residual, l.reconciled))

# 2. Otros asientos/pagos en Odoo sobre esos partners (excluyendo apertura y nuestros cheques en borrador)
other_moves = Move.search([
    ('company_id', '=', company.id),
    ('id', 'not in', ap_moves.ids),
    ('partner_id', 'in', list(delta_pids)),
    ('state', '!=', 'cancel'),
])
# Excluir asientos de nuestros 51 cheques de terceros que fueron a 6.0.0.00.030
real_other_moves = other_moves.filtered(lambda m: not any(
    l.account_id.code == '6.0.0.00.030' for l in m.line_ids
) and not (m.payment_ids and all((p.memo or '').startswith(('Cheque Tercero NroInt ', 'Cheque Propio Chq ')) for p in m.payment_ids)))

print('  Otros asientos reales en Odoo sobre partners del delta: %s' % len(real_other_moves))
for m in real_other_moves[:30]:
    print('    [move id=%s] %s | %s | state=%s | partner=%s | total=%.2f' % (
        m.id, m.name, m.date, m.state, m.partner_id.name[:30], m.amount_total))

other_pays = Pay.search([
    ('company_id', '=', company.id),
    ('partner_id', 'in', list(delta_pids)),
    ('state', '!=', 'cancel'),
    ('memo', 'not like', 'Cheque Tercero NroInt %'),
    ('memo', 'not like', 'Cheque Propio Chq %'),
])
print('  Pagos manuales en Odoo sobre partners del delta: %s' % len(other_pays))
for p in other_pays[:30]:
    print('    [pay id=%s] %s | %s | state=%s | partner=%s | amount=%.2f' % (
        p.id, p.name, p.date, p.state, p.partner_id.name[:30], p.amount))
__EOF_AUDIT__
cat > ~/tmp/delta_saldos_1712/scripts/02_aplicar_delta_1712.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Aplicar asiento delta 15/12 -> 17/12 en Producción (contra cuenta puente 6.0.0.00.030)
# Por defecto DRY_RUN=True (rollback). Para aplicar: DRY_RUN=0
# Opcional: MODE=ONLY_ALTAS para cargar solo nuevas facturas/NC sin las bajas del 16-17/12.
import os
import re
from collections import defaultdict

company = get_company()
DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')
DELTA_DATE = os.environ.get('DELTA_DATE', '2026-12-17').strip()
JOURNAL_CODE = os.environ.get('JOURNAL_CODE', 'MISC').strip()
BRIDGE_ACC_CODE = os.environ.get('BRIDGE_ACC_CODE', '6.0.0.00.030').strip()
MODE = os.environ.get('MODE', 'ALL').strip().upper()  # ALL | ONLY_ALTAS

REF_DELTA_CLI = 'APERTURA-DELTA-CLIENTES-1712'
REF_DELTA_PRO = 'APERTURA-DELTA-PROVEEDORES-1712'

h('02 - APLICAR DELTA SALDOS 17/12 (%s | DRY_RUN=%s | DATE=%s | MODE=%s)' % (
    company.name, DRY_RUN, DELTA_DATE, MODE))

data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_delta_data.py'),
    os.path.expanduser('~/tmp/delta_saldos_1712/scripts/_delta_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
if not data_file:
    raise RuntimeError('No se encontró scripts/_delta_data.py')
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

Journal = env['account.journal'].with_company(company)
journal = Journal.search([('company_id', '=', company.id), ('code', '=', JOURNAL_CODE), ('type', '=', 'general')], limit=1)
if not journal:
    raise RuntimeError('No se encontró diario %s' % JOURNAL_CODE)

Account = env['account.account'].with_company(company)
co_dom = [('company_ids', 'in', [company.id])] if has_field('account.account', 'company_ids') else []
bridge_acc = Account.search([('code', '=', BRIDGE_ACC_CODE)] + co_dom, limit=1)
if not bridge_acc:
    raise RuntimeError('No se encontró cuenta puente %s' % BRIDGE_ACC_CODE)

default_rec = Account.search([('code', '=', '1.1.3.01.010'), ('account_type', '=', 'asset_receivable')] + co_dom, limit=1)
default_pay = Account.search([('code', '=', '2.1.1.01.010'), ('account_type', '=', 'liability_payable')] + co_dom, limit=1)

def norm(s):
    s = (s or '').upper().strip()
    s = re.sub(r'[.,]+', ' ', s)
    return re.sub(r'\s+', ' ', s)

Partner = env['res.partner'].with_company(company).with_context(active_test=False)
all_p = Partner.search(['|', ('company_id', '=', False), ('company_id', '=', company.id)])
by_ref = {}
by_name = {}
for p in all_p:
    if p.ref:
        by_ref.setdefault(p.ref.strip().upper(), []).append(p)
    nn = norm(p.name)
    if nn:
        by_name.setdefault(nn, []).append(p)

ar_country = env['res.country'].search([('code', '=', 'AR')], limit=1)
ri_type = (env['l10n_ar.afip.responsibility.type'].search([('code', '=', '1')], limit=1)
           if 'l10n_ar.afip.responsibility.type' in env else False)
created_partners = []

def resolve_partner(cod, name, role):
    kref = cod.strip().upper()
    ms = by_ref.get(kref, [])
    if not ms:
        ms = by_name.get(norm(name), [])
    if len(ms) > 1:
        raise RuntimeError('Coincidencia múltiple para %s (%s): %s' % (cod, name, [(m.id, m.ref, m.name) for m in ms]))
    if len(ms) == 1:
        return ms[0]
    clean_name = re.sub(r'\s+', ' ', name).strip()
    vals = {
        'name': clean_name,
        'ref': cod.strip(),
        'company_type': 'company',
        'country_id': ar_country.id if ar_country else False,
    }
    if ri_type and has_field('res.partner', 'l10n_ar_afip_responsibility_type_id'):
        vals['l10n_ar_afip_responsibility_type_id'] = ri_type.id
    if role == 'customer' and has_field('res.partner', 'customer_rank'):
        vals['customer_rank'] = 1
    if role == 'supplier' and has_field('res.partner', 'supplier_rank'):
        vals['supplier_rank'] = 1
    p = env['res.partner'].with_company(company).create(vals)
    by_ref.setdefault(kref, []).append(p)
    by_name.setdefault(norm(clean_name), []).append(p)
    created_partners.append((role, cod, clean_name, p.id))
    return p

def create_delta_move(move_ref, orig_ref, role, partner_list, line_list):
    if MODE == 'ONLY_ALTAS':
        line_list = [x for x in line_list if x[5] in ('ALTA', 'AJUSTE')]
    sub('Procesando %s (%s líneas, MODE=%s)' % (move_ref, len(line_list), MODE))
    Move = env['account.move'].with_company(company)
    existing = Move.search([('company_id', '=', company.id), ('ref', '=', move_ref), ('state', '!=', 'cancel')], limit=1)
    if existing:
        print('  !! YA EXISTE asiento %s [id=%s, state=%s]. Omitido.' % (existing.name, existing.id, existing.state))
        return existing

    pmap = {}
    amap = {}
    for cod, nom, _so, _sn, _dl in partner_list:
        p = resolve_partner(cod, nom, role)
        pmap[cod] = p
        if role == 'customer':
            acc = p.property_account_receivable_id
            if not acc or acc.account_type != 'asset_receivable' or not acc.reconcile:
                acc = default_rec
        else:
            acc = p.property_account_payable_id
            if not acc or acc.account_type != 'liability_payable' or not acc.reconcile:
                acc = default_pay
        amap[cod] = acc

    cmds = []
    tot_d = 0.0
    tot_c = 0.0
    delta_by_pid = defaultdict(float)
    skipped_already_in_odoo = []

    # Buscar facturas reales ya cargadas en Odoo para esos partners (ej. compras 16-17/12 cargadas manual)
    existing_partner_moves = Move.search([
        ('company_id', '=', company.id),
        ('partner_id', 'in', [p.id for p in pmap.values()]),
        ('move_type', 'in', ['in_invoice', 'in_refund', 'out_invoice', 'out_refund']),
        ('state', '!=', 'cancel'),
    ])
    moves_by_pid = defaultdict(list)
    for em in existing_partner_moves:
        moves_by_pid[em.partner_id.id].append(em)

    for cod, _nom, label, d_vto, imp, tmov in line_list:
        p = pmap[cod]
        acc = amap[cod]
        if tmov == 'ALTA':
            # Extraer PPPPP-NNNNNNNN desde ncomp (ej. A0000300083681 -> 00003-00083681)
            m_num = re.search(r'[A-Z0-9](\d{5})(\d{8})', label)
            if m_num:
                fmt_num = '%s-%s' % (m_num.group(1), m_num.group(2))
                dup_m = next((em for em in moves_by_pid.get(p.id, []) if fmt_num in (em.name or '')), None)
                if dup_m:
                    skipped_already_in_odoo.append((cod, p.name, label, imp, dup_m.id, dup_m.name))
                    continue

        if imp > 0:
            deb, cre = round(imp, 2), 0.0
        else:
            deb, cre = 0.0, round(abs(imp), 2)
        tot_d = round(tot_d + deb, 2)
        tot_c = round(tot_c + cre, 2)
        delta_by_pid[p.id] = round(delta_by_pid[p.id] + (deb - cre), 2)
        cmds.append((0, 0, {
            'partner_id': p.id,
            'account_id': acc.id,
            'name': label,
            'date_maturity': d_vto or DELTA_DATE,
            'debit': deb,
            'credit': cre,
        }))

    if skipped_already_in_odoo:
        print('  Omitidas por ya existir como comprobante en Odoo (%s):' % len(skipped_already_in_odoo))
        for sk in skipped_already_in_odoo:
            print('    %s (%s) | %s | imp=%.2f -> ya existe [id=%s] %s' % sk)

    net = round(tot_d - tot_c, 2)
    b_deb, b_cre = (0.0, net) if net > 0 else (abs(net), 0.0)
    cmds.append((0, 0, {
        'partner_id': False,
        'account_id': bridge_acc.id,
        'name': 'Contrapartida %s' % move_ref,
        'debit': b_deb,
        'credit': b_cre,
    }))

    move = Move.create({
        'move_type': 'entry',
        'journal_id': journal.id,
        'company_id': company.id,
        'date': DELTA_DATE,
        'ref': move_ref,
        'line_ids': cmds,
    })
    move.action_post()
    print('  Asiento delta creado y publicado: %s (id=%s) | líneas=%s | Déb=%.2f | Cré=%.2f | Neto partners=%.2f' % (
        move.name, move.id, len(move.line_ids),
        sum(move.line_ids.mapped('debit')), sum(move.line_ids.mapped('credit')), net))

    # Validar delta por partner dentro del asiento recién creado
    act_delta = defaultdict(float)
    for ml in move.line_ids.filtered(lambda l: l.partner_id):
        act_delta[ml.partner_id.id] = round(act_delta[ml.partner_id.id] + ml.balance, 2)
    bad = [(pid, exp_v, act_delta.get(pid, 0.0)) for pid, exp_v in delta_by_pid.items()
           if abs(act_delta.get(pid, 0.0) - exp_v) >= 0.01]
    if bad:
        raise RuntimeError('Diferencias en delta por partner: %s' % bad[:10])
    print('  OK validación delta por partner: %s/%s coinciden al centavo!' % (
        len(delta_by_pid), len(delta_by_pid)))
    return move

create_delta_move(REF_DELTA_CLI, 'APERTURA-CLIENTES-DIM37', 'customer', CUSTOMER_DELTA_PARTNERS, CUSTOMER_DELTA_LINES)
create_delta_move(REF_DELTA_PRO, 'APERTURA-PROVEEDORES-DIM37', 'supplier', SUPPLIER_DELTA_PARTNERS, SUPPLIER_DELTA_LINES)

if created_partners:
    sub('Partners creados (%s)' % len(created_partners))
    for cp in created_partners:
        print('  %s | cod=%s | name=%r | id=%s' % cp)

sub('Control de persistencia (DRY_RUN=%s)' % DRY_RUN)
if DRY_RUN:
    env.cr.rollback()
    print('  [DRY_RUN=True] Se ejecutó env.cr.rollback(). Ningún dato fue guardado.')
    print('  Para aplicar definitivamente: DRY_RUN=0')
else:
    env.cr.commit()
    print('  [DRY_RUN=False] Se ejecutó env.cr.commit(). Delta guardado en la base.')
__EOF_AUDIT__
chmod +x ~/tmp/delta_saldos_1712/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/delta_saldos_1712:'; ls -R ~/tmp/delta_saldos_1712 | head -50

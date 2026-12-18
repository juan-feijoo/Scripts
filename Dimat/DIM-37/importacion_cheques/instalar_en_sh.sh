#!/bin/bash
# Pegar completo en el shell de Odoo.sh (o subir carpeta por Editor a ~/tmp/importacion_cheques)
mkdir -p ~/tmp/importacion_cheques/scripts && cd ~/tmp/importacion_cheques
cat > ~/tmp/importacion_cheques/run_all.sh <<'__EOF_AUDIT__'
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
cat > ~/tmp/importacion_cheques/scripts/_lib.py <<'__EOF_AUDIT__'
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
cat > ~/tmp/importacion_cheques/scripts/_cheques_data.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Cheques limpios para importar como pagos en borrador.
# TERCEROS: (fecha_pago, nro_cheque, cod_banco, nom_banco, razon_social, importe, nro_interno)
TERCEROS_CHEQUES = [
    ('2026-12-25', '90926342', '191', 'Banco Credicoop Coop. Ltdo.', 'DE LA TORRE MARIA KARINA', 2120023.26, '6408'),
    ('2027-02-25', '90926344', '191', 'Banco Credicoop Coop. Ltdo.', 'DE LA TORRE MARIA KARINA', 2120023.26, '6410'),
    ('2027-05-25', '90926347', '191', 'Banco Credicoop Coop. Ltdo.', 'DE LA TORRE MARIA KARINA', 2120023.26, '6411'),
    ('2027-04-25', '90926346', '191', 'Banco Credicoop Coop. Ltdo.', 'DE LA TORRE MARIA KARINA', 2120023.26, '6412'),
    ('2027-03-25', '90926345', '191', 'Banco Credicoop Coop. Ltdo.', 'DE LA TORRE MARIA KARINA', 2120023.26, '6413'),
    ('2027-02-05', '91952759', '191', 'Banco Credicoop Coop. Ltdo.', 'DE LA TORRE MARIA KARINA', 695683.45, '8224'),
    ('2027-01-31', '91952758', '191', 'Banco Credicoop Coop. Ltdo.', 'DE LA TORRE MARIA KARINA', 1890844.54, '8225'),
    ('2027-02-12', '91952770', '191', 'Banco Credicoop Coop. Ltdo.', 'DE LA TORRE MARIA KARINA', 2564282.29, '8260'),
    ('2027-01-15', '169882', '011', 'Banco de la Nación Argentina', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 58767738.82, '8333'),
    ('2027-01-22', '169886', '011', 'Banco de la Nación Argentina', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 49413660.01, '8334'),
    ('2027-01-02', '169795', '011', 'Banco de la Nación Argentina', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 1207263.79, '8335'),
    ('2026-12-30', '169735', '011', 'Banco de la Nación Argentina', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 37081281.21, '8336'),
    ('2027-02-08', '52458196', '191', 'Banco Credicoop Coop. Ltdo.', 'CLINICA BOEDO SOCIEDAD DE RESPONSABILIDAD LIMITADA', 626719.5, '8391'),
    ('2027-02-26', '7546', '027', 'Banco Superville Societe Generale SA', 'GERENCIAMIENTO HOSPITALARIO S.A.', 4661039.75, '8404'),
    ('2027-01-26', '81570801', '072', 'santander', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 483000.0, '8406'),
    ('2027-01-28', '81570802', '072', 'santander', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 483100.0, '8407'),
    ('2027-02-01', '81570803', '072', 'santander', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 483329.31, '8408'),
    ('2027-02-01', '11828926', '014', 'Banco de la Provincia de Buenos Aires', 'DOCTUS DIAGNOSTICO S.R.L.', 3744573.0, '8410'),
    ('2027-02-08', '71495572', '285', 'Banco Macro de Misiones SA', 'DROGUERIA LUMA S.A.', 3038189.8, '8434'),
    ('2027-02-04', '71495429', '285', 'Banco Macro de Misiones SA', 'DROGUERIA LUMA S.A.', 5300000.0, '8438'),
    ('2027-02-17', '71495461', '285', 'Banco Macro de Misiones SA', 'DROGUERIA LUMA S.A.', 5400000.0, '8440'),
    ('2027-03-05', '91952773', '191', 'Banco Credicoop Coop. Ltdo.', 'DE LA TORRE MARIA KARINA', 5269584.36, '8448'),
    ('2027-02-03', '81570806', '072', 'santander', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 631000.0, '8449'),
    ('2027-02-05', '81570807', '072', 'santander', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 631900.0, '8450'),
    ('2027-02-10', '81570808', '072', 'santander', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 632855.12, '8451'),
    ('2027-02-09', '10327', '072', 'santander', 'BIOCIEN SRL', 1609888.75, '8455'),
    ('2027-02-23', '52458288', '191', 'Banco Credicoop Coop. Ltdo.', 'CLINICA BOEDO SOCIEDAD DE RESPONSABILIDAD LIMITADA', 939562.63, '8461'),
    ('2027-02-10', '11828946', '014', 'Banco de la Provincia de Buenos Aires', 'DOCTUS DIAGNOSTICO S.R.L.', 6705281.0, '8462'),
    ('2027-02-18', '7842', '027', 'Banco Superville Societe Generale SA', 'ORGANIZACION MEDICA S.A.', 1889960.08, '8466'),
    ('2026-12-29', '201', '011', 'Banco de la Nación Argentina', 'ASOC. MUTUAL FARBIO DE FARMACEUTICOS Y BIOQUIM.', 992106.81, '8472'),
    ('2027-01-17', '64', '072', 'santander', 'GRUPO DIAGNOSTICO S.R.L.', 513213.93, '8473'),
    ('2027-01-20', '65', '072', 'santander', 'GRUPO DIAGNOSTICO S.R.L.', 96066.38, '8474'),
    ('2027-01-15', '81570811', '072', 'santander', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 399000.0, '8475'),
    ('2027-01-17', '81570812', '072', 'santander', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 399200.0, '8476'),
    ('2027-01-19', '81570813', '072', 'santander', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 399401.03, '8477'),
    ('2027-01-29', '86492109', '027', 'Banco Superville Societe Generale SA', 'CLINICA PRIVADA SAN MARCOS S.A.', 977182.21, '8478'),
    ('2027-01-31', '86492110', '027', 'Banco Superville Societe Generale SA', 'CLINICA PRIVADA SAN MARCOS S.A.', 769048.0, '8479'),
    ('2027-02-15', '11828957', '014', 'Banco de la Provincia de Buenos Aires', 'DOCTUS DIAGNOSTICO S.R.L.', 325234.0, '8480'),
    ('2027-02-28', '52458311', '191', 'Banco Credicoop Coop. Ltdo.', 'CLINICA BOEDO SOCIEDAD DE RESPONSABILIDAD LIMITADA', 1742466.54, '8481'),
    ('2027-03-12', '954106', '017', 'Banco Francés del  Río de la Plata', 'SILVER CROSS AMERICA INC. S.A.', 4216898.19, '8488'),
    ('2027-01-20', '81890334', '072', 'santander', 'CLINICA DEL NIÑO DE QUILMES S.A.', 1338084.26, '8489'),
    ('2027-01-15', '13557', '072', 'santander', 'PRESTACIONES DE EXCELENCIA S.A.', 1781929.46, '8491'),
    ('2027-01-19', '31341912', '191', 'Banco Credicoop Coop. Ltdo.', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 490344.39, '8492'),
    ('2027-01-21', '31341913', '191', 'Banco Credicoop Coop. Ltdo.', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 490344.39, '8493'),
    ('2027-01-23', '31341914', '191', 'Banco Credicoop Coop. Ltdo.', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 490344.39, '8494'),
    ('2027-01-26', '31342025', '191', 'Banco Credicoop Coop. Ltdo.', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 424513.06, '8495'),
    ('2027-02-24', '52458313', '191', 'Banco Credicoop Coop. Ltdo.', 'CLINICA BOEDO SOCIEDAD DE RESPONSABILIDAD LIMITADA', 34395.62, '8496'),
    ('2027-01-22', '20501467', '191', 'Banco Credicoop Coop. Ltdo.', 'MEDISTORE S.R.L.', 187065.45, '8505'),
    ('2027-02-13', '90025943', '017', 'Banco Francés del  Río de la Plata', 'INST. MEDICO ARG. DE REHABILITACION S R L', 769854.82, '8507'),
    ('2027-01-24', '90025939', '017', 'Banco Francés del  Río de la Plata', 'INST. MEDICO ARG. DE REHABILITACION S R L', 379310.78, '8508'),
    ('2027-01-03', '90025938', '017', 'Banco Francés del  Río de la Plata', 'INST. MEDICO ARG. DE REHABILITACION S R L', 924038.7, '8509'),
]
# PROPIOS (>= 2026-12-16, Estado=Al Cobro): (fecha_pago, nro_cheque, cod_banco, nom_banco, chequera, importe)
PROPIOS_CHEQUES = [
    ('2026-12-16', '62198760', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 4676391.02),
    ('2026-12-16', '7901', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2393772.87),
    ('2026-12-16', '7909', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 147840.77),
    ('2026-12-16', '8040', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1556742.66),
    ('2026-12-16', '8041', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 925958.88),
    ('2026-12-16', '8046', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 110942.48),
    ('2026-12-16', '8169', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 107794.34),
    ('2026-12-16', '8170', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2925636.35),
    ('2026-12-17', '7763', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1186411.63),
    ('2026-12-17', '8049', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 716208.7),
    ('2026-12-17', '8051', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2823904.42),
    ('2026-12-17', '8175', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2935728.24),
    ('2026-12-17', '8176', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 191251.68),
    ('2026-12-17', '8177', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1014326.66),
    ('2026-12-18', '7973', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 17386008.26),
    ('2026-12-18', '8054', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 6507653.74),
    ('2026-12-18', '8062', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2247916.58),
    ('2026-12-18', '8179', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 112100.0),
    ('2026-12-19', '58484271', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 12477309.11),
    ('2026-12-19', '8066', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 269822.66),
    ('2026-12-21', '7930', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 825336.97),
    ('2026-12-21', '7990', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 13274126.02),
    ('2026-12-22', '7934', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 6478393.73),
    ('2026-12-23', '7798', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 4247303.49),
    ('2026-12-23', '7939', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 560172.71),
    ('2026-12-23', '8068', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1466396.66),
    ('2026-12-24', '8071', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1071667.17),
    ('2026-12-24', '8075', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1823399.13),
    ('2026-12-25', '8017', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2333773.6),
    ('2026-12-25', '8081', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 359380.0),
    ('2026-12-25', '8084', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 448916.92),
    ('2026-12-26', '7943', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 184244.35),
    ('2026-12-26', '8078', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 59023.03),
    ('2026-12-27', '7950', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1373697.68),
    ('2026-12-27', '8012', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1616665.11),
    ('2026-12-27', '8020', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2031735.72),
    ('2026-12-27', '8090', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 554374.09),
    ('2026-12-27', '8095', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 10741724.9),
    ('2026-12-28', '7955', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 81305.61),
    ('2026-12-28', '7961', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 706545.65),
    ('2026-12-28', '8038', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 8232590.37),
    ('2026-12-28', '8058', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 5522484.32),
    ('2026-12-28', '8157', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 5626000.0),
    ('2026-12-29', '8052', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 502332.03),
    ('2026-12-30', '7848', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2626713.78),
    ('2026-12-30', '7968', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 545021.8),
    ('2026-12-30', '7970', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 509811.57),
    ('2026-12-30', '8100', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1125442.5),
    ('2026-12-31', '8102', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1492621.28),
    ('2026-12-31', '8143', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 808359.0),
    ('2027-01-01', '7205', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 5840282.32),
    ('2027-01-01', '8039', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2900517.7),
    ('2027-01-01', '8050', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 876091.09),
    ('2027-01-01', '8107', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 280263.83),
    ('2027-01-01', '8108', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 201414.35),
    ('2027-01-01', '8140', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 4557573.24),
    ('2027-01-02', '8113', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 56152.58),
    ('2027-01-03', '7981', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 309965.76),
    ('2027-01-03', '8065', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 321313.49),
    ('2027-01-04', '7988', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 492216.0),
    ('2027-01-05', '7850', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1729253.61),
    ('2027-01-05', '8006', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1191670.86),
    ('2027-01-05', '8070', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 27088466.03),
    ('2027-01-07', '8125', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2675029.88),
    ('2027-01-09', '8067', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 3623801.79),
    ('2027-01-09', '8076', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 271750.18),
    ('2027-01-09', '8168', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1175575.5),
    ('2027-01-10', '8018', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2333773.6),
    ('2027-01-10', '8079', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 5755219.1),
    ('2027-01-10', '8083', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 8304450.54),
    ('2027-01-10', '8138', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1300071.58),
    ('2027-01-11', '8032', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 12456945.53),
    ('2027-01-11', '8091', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 3939079.36),
    ('2027-01-11', '8151', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 3568342.67),
    ('2027-01-12', '8098', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 433637.27),
    ('2027-01-12', '8153', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 218279.82),
    ('2027-01-12', '8154', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1066711.84),
    ('2027-01-13', '8043', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 191907.7),
    ('2027-01-14', '7890', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 736684.87),
    ('2027-01-14', '8171', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 8855012.78),
    ('2027-01-15', '8097', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1560493.68),
    ('2027-01-15', '8161', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 999513.22),
    ('2027-01-15', '8162', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 6643324.76),
    ('2027-01-15', '8163', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2622076.38),
    ('2027-01-15', '8183', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 373235.93),
    ('2027-01-16', '7902', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2393772.87),
    ('2027-01-16', '7910', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 147840.76),
    ('2027-01-17', '8055', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 171899.67),
    ('2027-01-17', '8124', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 41314099.54),
    ('2027-01-18', '8060', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 146118.26),
    ('2027-01-18', '8180', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2230976.67),
    ('2027-01-18', '8186', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1727246.24),
    ('2027-01-20', '8072', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1012220.78),
    ('2027-01-21', '7931', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 825336.7),
    ('2027-01-22', '7935', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 6478393.73),
    ('2027-01-23', '7940', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 560172.72),
    ('2027-01-24', '8134', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 7987903.12),
    ('2027-01-25', '8085', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 7681979.27),
    ('2027-01-25', '8148', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 6098462.49),
    ('2027-01-26', '8093', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1108762.64),
    ('2027-01-27', '8101', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 119620.59),
    ('2027-01-28', '7962', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 706545.65),
    ('2027-01-29', '8053', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 502332.03),
    ('2027-01-29', '8158', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 5626000.0),
    ('2027-01-30', '7971', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 509811.57),
    ('2027-01-30', '8105', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 79632.1),
    ('2027-01-30', '8139', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 376293.68),
    ('2027-01-30', '8155', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 3701644.03),
    ('2027-02-02', '8115', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 97349.47),
    ('2027-02-02', '8117', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 309089.16),
    ('2027-02-03', '7982', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 309965.76),
    ('2027-02-03', '8122', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2758351.2),
    ('2027-02-05', '8007', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1191670.86),
    ('2027-02-07', '8184', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 828659.41),
    ('2027-02-09', '62198710', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 3630944.39),
    ('2027-02-11', '7378', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2821439.0),
    ('2027-02-13', '58484553', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 13803012.7),
    ('2027-02-13', '8044', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 191907.69),
    ('2027-02-13', '8172', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 8855012.78),
    ('2027-02-16', '8174', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 308506.68),
    ('2027-02-16', '8181', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1314793.25),
    ('2027-02-17', '8185', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 105661.29),
    ('2027-02-18', '8061', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 146118.26),
    ('2027-02-20', '8073', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1012220.72),
    ('2027-02-23', '8159', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 5628589.0),
    ('2027-02-25', '8086', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 7681979.28),
    ('2027-02-26', '8094', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1108762.64),
    ('2027-03-01', '8106', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 79632.12),
    ('2027-03-02', '7206', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 5840282.32),
    ('2027-03-02', '8118', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 309089.16),
    ('2027-03-03', '8123', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2758351.19),
    ('2027-03-12', '8033', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 12456945.53),
    ('2027-03-15', '8173', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 8855012.77),
    ('2027-03-18', '8182', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 1314793.26),
    ('2027-04-10', '58484632', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 3359833.89),
    ('2027-04-12', '7379', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2821439.0),
    ('2027-05-01', '7207', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 5840282.32),
    ('2027-06-11', '7380', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 2821439.01),
    ('2027-06-30', '62198735', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 5840282.32),
    ('2027-08-29', '62198736', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 5840282.32),
    ('2027-09-08', '8036', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 12456945.53),
    ('2027-10-28', '62198737', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 5840282.32),
    ('2027-11-07', '8037', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 12456945.53),
    ('2028-05-05', '62198757', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 37370836.63),
    ('2030-04-12', '687', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 74047.85),
    ('2030-07-22', '715', '004', 'BANCO DE GALICIA Y BS AS S.A.U', '999', 20301.38),
]
__EOF_AUDIT__
cat > ~/tmp/importacion_cheques/scripts/01_importar_cheques.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Importación de cheques de terceros y propios como pagos en borrador
# Por defecto corre en DRY_RUN=True (hace rollback al final).
# Para confirmar cambios en DB: DRY_RUN=0 odoo-bin shell ...
import os
import re

company = get_company()
DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')
PAYMENT_DATE = os.environ.get('PAYMENT_DATE', '2026-12-16').strip()
THIRD_JOURNAL_CODE = os.environ.get('THIRD_JOURNAL_CODE', 'CSH2').strip()
OWN_JOURNAL_CODE = os.environ.get('OWN_JOURNAL_CODE', 'BNK3').strip()

h('01 - IMPORTACIÓN DE CHEQUES EN BORRADOR (%s | DRY_RUN=%s | DATE=%s)' % (
    company.name, DRY_RUN, PAYMENT_DATE))

data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_cheques_data.py'),
    os.path.expanduser('~/tmp/importacion_cheques/scripts/_cheques_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
if not data_file:
    raise RuntimeError('No se encontró scripts/_cheques_data.py en: %s' % data_paths)
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

print('Dataset cargado: %s cheques de terceros, %s cheques propios (>= 2026-12-16)' % (
    len(TERCEROS_CHEQUES), len(PROPIOS_CHEQUES)))

# 1. Diarios y métodos de pago
Journal = env['account.journal'].with_company(company)
MethodLine = env['account.payment.method.line']

j_third = Journal.search([('company_id', '=', company.id), ('code', '=', THIRD_JOURNAL_CODE)], limit=1)
if not j_third:
    raise RuntimeError('No se encontró diario %s para cheques de terceros' % THIRD_JOURNAL_CODE)
ml_third = MethodLine.search([
    ('journal_id', '=', j_third.id),
    ('payment_type', '=', 'inbound'),
    ('code', '=', 'new_third_party_checks'),
], limit=1)
if not ml_third:
    raise RuntimeError('No se encontró método inbound new_third_party_checks en %s' % j_third.code)

j_own = Journal.search([('company_id', '=', company.id), ('code', '=', OWN_JOURNAL_CODE)], limit=1)
if not j_own:
    raise RuntimeError('No se encontró diario %s para cheques propios' % OWN_JOURNAL_CODE)
ml_own = MethodLine.search([
    ('journal_id', '=', j_own.id),
    ('payment_type', '=', 'outbound'),
    ('code', '=', 'own_checks'),
], limit=1)
if not ml_own:
    raise RuntimeError('No se encontró método outbound own_checks en %s' % j_own.code)

print('Terceros -> Diario [%s] %s | Método [%s] %s' % (j_third.id, j_third.code, ml_third.id, ml_third.name))
print('Propios  -> Diario [%s] %s | Método [%s] %s' % (j_own.id, j_own.code, ml_own.id, ml_own.name))

# 2. Mapa de bancos por BIC
BANK_BIC_MAP = {
    '004': 'BANCOGALICIA',
    '011': 'BNA',
    '014': 'BAPROPAGOS',
    '017': 'BANCOFRANCES',
    '027': 'SUPERVIELLE',
    '072': 'SANTANDERRIO',
    '191': 'BANCOCREDICOOP',
    '285': 'MACRO',
}
Bank = env['res.bank']
bank_by_code = {}
for cod, bic in BANK_BIC_MAP.items():
    b = Bank.search([('bic', '=', bic)], limit=1)
    if not b:
        raise RuntimeError('No se encontró res.bank con bic=%s (cod=%s)' % (bic, cod))
    bank_by_code[cod] = b

# 3. Mapa de clientes por nombre normalizado
def norm(s):
    s = (s or '').upper().strip()
    s = re.sub(r'[.,]+', ' ', s)
    return re.sub(r'\s+', ' ', s)

Partner = env['res.partner'].with_company(company).with_context(active_test=False)
all_p = Partner.search(['|', ('company_id', '=', False), ('company_id', '=', company.id)])
by_name = {}
for p in all_p:
    by_name.setdefault(norm(p.name), []).append(p)

Pay = env['account.payment'].with_company(company)
Check = env['l10n_latam.check'].with_company(company)

# 4. Importar Cheques de Terceros (En Cartera -> borrador)
sub('Importando Cheques de Terceros (%s)' % len(TERCEROS_CHEQUES))
created_t = 0
skipped_t = 0
sum_t = 0.0

for fecha_pago, nro_chk, cod_bco, nom_bco, raz, imp, nro_int in TERCEROS_CHEQUES:
    ms = by_name.get(norm(raz), [])
    if len(ms) != 1:
        raise RuntimeError('Cliente no único para cheque %s (%r): %s' % (nro_chk, raz, ms))
    partner = ms[0]
    bank = bank_by_code[cod_bco]

    existing = Check.search([
        ('company_id', '=', company.id),
        ('name', '=', nro_chk),
        ('bank_id', '=', bank.id),
        ('amount', '=', imp),
        ('payment_date', '=', fecha_pago),
    ], limit=1)
    if existing and existing.payment_id.state != 'cancel':
        skipped_t += 1
        sum_t = round(sum_t + imp, 2)
        continue

    memo = 'Cheque Tercero NroInt %s | %s' % (nro_int, raz)
    pvals = {
        'payment_type': 'inbound',
        'partner_type': 'customer',
        'partner_id': partner.id,
        'journal_id': j_third.id,
        'payment_method_line_id': ml_third.id,
        'date': PAYMENT_DATE,
        'amount': imp,
        'memo': memo,
        'l10n_latam_new_check_ids': [(0, 0, {
            'name': nro_chk,
            'payment_date': fecha_pago,
            'amount': imp,
            'bank_id': bank.id,
            'issuer_vat': partner.vat or '',
            'memo': 'NroInt %s' % nro_int,
        })],
    }
    pay = Pay.create(pvals)
    if pay.state != 'draft' or len(pay.l10n_latam_new_check_ids) != 1 or abs(pay.amount - imp) >= 0.01:
        raise RuntimeError('Validación fallida en cheque tercero %s: state=%s chks=%s amount=%s' % (
            nro_chk, pay.state, len(pay.l10n_latam_new_check_ids), pay.amount))
    created_t += 1
    sum_t = round(sum_t + imp, 2)

print('  Terceros creados=%s | omitidos=%s | suma=%.2f' % (created_t, skipped_t, sum_t))

# 5. Importar Cheques Propios (>= 2026-12-16, Al Cobro -> borrador sin partner)
sub('Importando Cheques Propios (%s)' % len(PROPIOS_CHEQUES))
created_p = 0
skipped_p = 0
sum_p = 0.0
comp_vat = company.partner_id.vat or ''

for fecha_pago, nro_chk, cod_bco, nom_bco, chequera, imp in PROPIOS_CHEQUES:
    bank = bank_by_code[cod_bco]
    existing = Check.search([
        ('company_id', '=', company.id),
        ('name', '=', nro_chk),
        ('bank_id', '=', bank.id),
        ('amount', '=', imp),
        ('payment_date', '=', fecha_pago),
    ], limit=1)
    if existing and existing.payment_id.state != 'cancel':
        skipped_p += 1
        sum_p = round(sum_p + imp, 2)
        continue

    memo = 'Cheque Propio Chq %s | Chequera %s' % (nro_chk, chequera)
    pvals = {
        'payment_type': 'outbound',
        'partner_type': 'supplier',
        'partner_id': False,
        'journal_id': j_own.id,
        'payment_method_line_id': ml_own.id,
        'date': PAYMENT_DATE,
        'amount': imp,
        'memo': memo,
        'l10n_latam_new_check_ids': [(0, 0, {
            'name': nro_chk,
            'payment_date': fecha_pago,
            'amount': imp,
            'bank_id': bank.id,
            'issuer_vat': comp_vat,
            'memo': 'Chequera %s' % chequera,
        })],
    }
    pay = Pay.create(pvals)
    if pay.state != 'draft' or len(pay.l10n_latam_new_check_ids) != 1 or abs(pay.amount - imp) >= 0.01:
        raise RuntimeError('Validación fallida en cheque propio %s: state=%s chks=%s amount=%s' % (
            nro_chk, pay.state, len(pay.l10n_latam_new_check_ids), pay.amount))
    created_p += 1
    sum_p = round(sum_p + imp, 2)

print('  Propios creados=%s | omitidos=%s | suma=%.2f' % (created_p, skipped_p, sum_p))

sub('Verificación global de totales')
exp_t = round(sum(x[5] for x in TERCEROS_CHEQUES), 2)
exp_p = round(sum(x[5] for x in PROPIOS_CHEQUES), 2)
print('  Terceros: actual=%.2f | esperado=%.2f | diff=%.2f' % (sum_t, exp_t, sum_t - exp_t))
print('  Propios : actual=%.2f | esperado=%.2f | diff=%.2f' % (sum_p, exp_p, sum_p - exp_p))

sub('Control de persistencia (DRY_RUN=%s)' % DRY_RUN)
if DRY_RUN:
    env.cr.rollback()
    print('  [DRY_RUN=True] Se ejecutó env.cr.rollback(). Ningún dato fue guardado en la base.')
    print('  Para aplicar definitivamente, ejecutá con: DRY_RUN=0')
else:
    env.cr.commit()
    print('  [DRY_RUN=False] Se ejecutó env.cr.commit(). Cheques en borrador guardados en la base.')
__EOF_AUDIT__
cat > ~/tmp/importacion_cheques/scripts/02_verificar_cheques.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Verificación post-importación de cheques en borrador (solo lectura)
import os

company = get_company()
h('02 - VERIFICACIÓN DE CHEQUES EN ODOO (%s)' % company.name)

data_paths = [
    os.path.join(os.getcwd(), 'scripts', '_cheques_data.py'),
    os.path.expanduser('~/tmp/importacion_cheques/scripts/_cheques_data.py'),
]
data_file = next((p for p in data_paths if os.path.exists(p)), None)
with open(data_file, 'r', encoding='utf-8') as _f:
    exec(_f.read(), globals())

Pay = env['account.payment'].with_company(company)
for label, domain, exp_cnt, exp_sum in [
    ('Cheques de Terceros (CSH2 inbound)',
     [('company_id', '=', company.id), ('journal_id.code', '=', 'CSH2'), ('payment_type', '=', 'inbound'), ('state', '!=', 'cancel')],
     len(TERCEROS_CHEQUES), round(sum(x[5] for x in TERCEROS_CHEQUES), 2)),
    ('Cheques Propios (BNK3 outbound)',
     [('company_id', '=', company.id), ('journal_id.code', '=', 'BNK3'), ('payment_type', '=', 'outbound'), ('state', '!=', 'cancel')],
     len(PROPIOS_CHEQUES), round(sum(x[5] for x in PROPIOS_CHEQUES), 2)),
]:
    sub(label)
    pays = Pay.search(domain)
    tot = round(sum(pays.mapped('amount')), 2)
    states = {}
    for p in pays:
        states[p.state] = states.get(p.state, 0) + 1
    print('  Encontrados: %s (esperado %s) | Estados: %s' % (len(pays), exp_cnt, states))
    print('  Suma total : %.2f (esperado %.2f) | Diff: %.2f' % (tot, exp_sum, tot - exp_sum))
    if pays:
        chks = pays.mapped('l10n_latam_new_check_ids')
        print('  Cheques l10n_latam.check vinculados: %s' % len(chks))
__EOF_AUDIT__
chmod +x ~/tmp/importacion_cheques/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/importacion_cheques:'; ls -R ~/tmp/importacion_cheques | head -50

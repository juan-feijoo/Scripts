#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/auditoria_produccion
mkdir -p ~/tmp/auditoria_produccion/scripts && cd ~/tmp/auditoria_produccion
cat > ~/tmp/auditoria_produccion/run_all.sh <<'__EOF_AUDIT__'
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
cat > ~/tmp/auditoria_produccion/scripts/_lib.py <<'__EOF_AUDIT__'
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
cat > ~/tmp/auditoria_produccion/scripts/01_entorno_contable.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Entorno contable, localización, cuentas, diarios y bloqueos
company = get_company()
h('01 - ENTORNO CONTABLE (%s, id=%s)' % (company.name, company.id))

sub('Compañías y monedas')
for c in env['res.company'].search([]):
    print('  [%s] %s | currency=%s | country=%s' % (
        c.id, c.name, c.currency_id.name, c.country_id.code if c.country_id else None))

sub('Módulos localización / contabilidad / custom')
mods = env['ir.module.module'].search([
    ('state', '=', 'installed'),
    '|', ('name', '=like', 'l10n_%'),
    '|', ('name', 'in', ['account', 'account_accountant', 'account_followup', 'account_batch_payment']),
         ('author', 'not ilike', 'Odoo S.A.'),
], order='name')
for m in mods:
    print('  %-40s %-15s author=%s' % (m.name, m.latest_version, m.author))

sub('Configuración contable y fechas de bloqueo (company)')
dump(company,
     prefixes=['l10n_ar_', 'fiscalyear_', 'anglo_saxon', 'tax_'],
     names=[
         'currency_id', 'fiscalyear_lock_date', 'period_lock_date',
         'sale_lock_date', 'purchase_lock_date', 'hard_lock_date',
         'tax_lock_date', 'account_opening_move_id', 'account_opening_date',
         'account_opening_journal_id', 'chart_template',
     ])

sub('Cuentas por cobrar / pagar (asset_receivable, liability_payable)')
accs = env['account.account'].with_company(company).search([
    ('account_type', 'in', ['asset_receivable', 'liability_payable']),
], order='code')
for a in accs:
    if has_field('account.account', 'company_ids') and company not in a.company_ids:
        continue
    print('  [id=%s] %-12s %-45s type=%s reconcile=%s' % (
        a.id, a.code, a.name, a.account_type, a.reconcile))

sub('Cuentas candidatas a puente de apertura / migración')
open_accs = env['account.account'].with_company(company).search([
    '|', '|', '|', '|',
    ('name', 'ilike', 'apertura'),
    ('name', 'ilike', 'migrac'),
    ('name', 'ilike', 'puente'),
    ('name', 'ilike', 'inicial'),
    ('account_type', '=', 'equity_unaffected'),
], order='code')
for a in open_accs:
    if has_field('account.account', 'company_ids') and company not in a.company_ids:
        continue
    print('  [id=%s] %-12s %-45s type=%s reconcile=%s' % (
        a.id, a.code, a.name, a.account_type, a.reconcile))

sub('Diarios contables (general / sale / purchase)')
journals = env['account.journal'].with_company(company).search([
    ('company_id', '=', company.id),
    ('type', 'in', ['general', 'sale', 'purchase', 'bank', 'cash']),
], order='type, code')
for j in journals:
    latam_docs = j.l10n_latam_use_documents if has_field('account.journal', 'l10n_latam_use_documents') else None
    afip_ws = j.l10n_ar_afip_ws if has_field('account.journal', 'l10n_ar_afip_ws') else None
    pos_num = j.l10n_ar_afip_pos_number if has_field('account.journal', 'l10n_ar_afip_pos_number') else None
    print('  [id=%s] %-8s %-35s type=%-8s latam_docs=%-5s pos=%-5s ws=%s def_acc=%s' % (
        j.id, j.code, j.name[:35], j.type, latam_docs, pos_num, afip_ws,
        j.default_account_id.code if j.default_account_id else None))

sub('Tipos de documento LATAM disponibles (si l10n_latam_invoice_document)')
if 'l10n_latam.document.type' in env:
    dts = env['l10n_latam.document.type'].search([('active', '=', True)], order='code')
    for dt in dts[:50]:
        print('  [id=%s] code=%-5s prefix=%-10s internal_type=%-15s %s' % (
            dt.id, dt.code, dt.doc_code_prefix, dt.internal_type, dt.name))
__EOF_AUDIT__
cat > ~/tmp/auditoria_produccion/scripts/02_movimientos_existentes.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Movimientos contables existentes y saldos abiertos actuales en Odoo
company = get_company()
h('02 - MOVIMIENTOS EXISTENTES Y SALDOS ABIERTOS (%s)' % company.name)

Move = env['account.move'].with_company(company)
Aml = env['account.move.line'].with_company(company)

sub('Resumen de account.move por move_type y state')
if hasattr(Move, '_read_group'):
    for mt, st, cnt, tot in Move._read_group(
        [('company_id', '=', company.id)],
        groupby=['move_type', 'state'],
        aggregates=['__count', 'amount_total:sum'],
    ):
        print('  %-18s %-10s count=%5d total=%18.2f' % (mt, st, cnt, tot or 0.0))
else:
    for g in Move.read_group(
        [('company_id', '=', company.id)],
        ['amount_total'],
        ['move_type', 'state'],
        lazy=False,
    ):
        print('  %-18s %-10s count=%5d total=%18.2f' % (
            g['move_type'], g['state'], g['__count'], g.get('amount_total', 0.0) or 0.0))

first_m = Move.search([('company_id', '=', company.id)], order='date asc, id asc', limit=1)
last_m = Move.search([('company_id', '=', company.id)], order='date desc, id desc', limit=1)
print('\n  Rango fechas account.move: %s -> %s' % (
    first_m.date if first_m else None, last_m.date if last_m else None))

sub('Pagos existentes (account.payment)')
Pay = env['account.payment'].with_company(company)
print('  Total pagos en compañía: %s' % Pay.search_count([('company_id', '=', company.id)]))

sub('Líneas abiertas en cuentas a cobrar / pagar (posted, reconciled=False)')
open_lines = Aml.search([
    ('company_id', '=', company.id),
    ('parent_state', '=', 'posted'),
    ('reconciled', '=', False),
    ('account_id.account_type', 'in', ['asset_receivable', 'liability_payable']),
])
print('  Cantidad de líneas abiertas: %s' % len(open_lines))

by_type = {}
by_partner = {}
for l in open_lines:
    at = l.account_id.account_type
    by_type[at] = by_type.get(at, 0.0) + l.amount_residual
    key = (at, l.partner_id.id or 0, l.partner_id.name or '<SIN PARTNER>')
    by_partner[key] = by_partner.get(key, 0.0) + l.amount_residual

for at, tot in sorted(by_type.items()):
    print('  Total abierto %-20s: %18.2f' % (at, tot))

if by_partner:
    sub('Top 25 partners con saldo abierto actual en Odoo')
    top = sorted(by_partner.items(), key=lambda x: abs(x[1]), reverse=True)[:25]
    for (at, pid, pname), bal in top:
        print('  [pid=%-6s] %-18s %-45s %15.2f' % (pid, at, pname[:45], bal))
__EOF_AUDIT__
cat > ~/tmp/auditoria_produccion/scripts/03_auditoria_partners_excel.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 03 - Cruce de partners de los Excel (Compras y Ventas) contra res.partner en Odoo
import re

company = get_company()
h('03 - AUDITORIA DE PARTNERS EXCEL VS ODOO (%s)' % company.name)

SUPPLIERS = [
    {'cod': 'ALFR00', 'name': 'ALFREDO C. GUTIERREZ', 'rows': 3, 'net': -508200.0, 'states': ['PENDIENTE']},
    {'cod': 'BBVA', 'name': 'BANCO BBVA ARGENTINA S.A.', 'rows': 7, 'net': -19757241.33, 'states': ['PENDIENTE']},
    {'cod': 'BHAU00', 'name': 'BHAURAC SA', 'rows': 2, 'net': 0.0, 'states': ['A CUENTA', 'PENDIENTE']},
    {'cod': 'BIOA00', 'name': 'BIOARS S.A.', 'rows': 2, 'net': 459859.08, 'states': ['A CUENTA']},
    {'cod': 'EURO00', 'name': 'EURO SWISS S.A.', 'rows': 2, 'net': 438441.67, 'states': ['IMPUTADO']},
    {'cod': 'FAB00', 'name': 'MANZANO TUSNELDA ALICIA', 'rows': 1, 'net': -829958.36, 'states': ['PENDIENTE']},
    {'cod': 'FUSAP', 'name': 'FUSAP S.R.L.', 'rows': 1, 'net': -1187010.0, 'states': ['PENDIENTE']},
    {'cod': 'GALI00', 'name': 'BANCO DE GALICIA Y BUENOS AIRES S A U', 'rows': 1, 'net': 933333.33, 'states': ['A CUENTA']},
    {'cod': 'ICNA', 'name': 'ICNA S.A.', 'rows': 1, 'net': 1464051.24, 'states': ['A CUENTA']},
    {'cod': 'INST00', 'name': 'INSTRUMENTAL PASTEUR S.R.L.', 'rows': 2, 'net': -288993.99, 'states': ['PENDIENTE']},
    {'cod': 'IRAO00', 'name': 'IRAOLA Y CIA S.A.', 'rows': 1, 'net': -1766641.99, 'states': ['PENDIENTE']},
    {'cod': 'LABO00', 'name': 'LABORATORIOS BRITANIA S.A.', 'rows': 4, 'net': 146561.87, 'states': ['A CUENTA', 'IMPUTADO']},
    {'cod': 'LABO04', 'name': 'LABORTEKNIC S.R.L.', 'rows': 14, 'net': 1815600.25, 'states': ['A CUENTA']},
    {'cod': 'LUMA00', 'name': 'LUMA', 'rows': 3, 'net': -1049400.0, 'states': ['PENDIENTE']},
    {'cod': 'MAX', 'name': 'MAXDENTAL', 'rows': 1, 'net': -2275000.0, 'states': ['PENDIENTE']},
    {'cod': 'MEDI00', 'name': 'MEDICA-TEC S.R.L.', 'rows': 3, 'net': -3577200.89, 'states': ['PENDIENTE']},
    {'cod': 'MONT00', 'name': 'MONTEBIO S.R.L.', 'rows': 1, 'net': 9446.31, 'states': ['A CUENTA']},
    {'cod': 'NG MED', 'name': 'NG MED S.R.L.', 'rows': 1, 'net': -4772055.49, 'states': ['PENDIENTE']},
    {'cod': 'NUSS', 'name': 'NUSS ROBERTO ORESTE', 'rows': 2, 'net': 0.0, 'states': ['A CUENTA']},
    {'cod': 'PAST00', 'name': 'PASTEUR S.R.L.', 'rows': 1, 'net': -123520.8, 'states': ['PENDIENTE']},
    {'cod': 'PROKO', 'name': 'PROKOPIC JUAN PABLO', 'rows': 1, 'net': -4400000.0, 'states': ['PENDIENTE']},
    {'cod': 'REFR', 'name': 'RUBERTO CRISTIAN ALBERTO', 'rows': 1, 'net': -2057000.0, 'states': ['PENDIENTE']},
    {'cod': 'SIST00', 'name': 'SISTEMAS ANALITICOS', 'rows': 4, 'net': -14033999.77, 'states': ['PENDIENTE']},
    {'cod': 'TENACT', 'name': 'TENACTA S. A.', 'rows': 1, 'net': -87053.89, 'states': ['PENDIENTE']},
    {'cod': 'VILANO', 'name': 'VILANOVA JUAN ANTONIO', 'rows': 1, 'net': -90000.0, 'states': ['PENDIENTE']},
    {'cod': 'WIEN00', 'name': 'WIENER LABORATORIOS S.A.I.C.', 'rows': 48, 'net': -471239055.01, 'states': ['PENDIENTE']},
]

CUSTOMERS = [
    {'cod': 'ADVENI', 'name': 'ADVENIR SALUD SAS', 'rows': 1, 'net': -3000.0, 'states': ['A CUENTA']},
    {'cod': 'AGUE00', 'name': 'MARCOS Y HUGO LIBEDINSKY S A', 'rows': 21, 'net': 13846027.54, 'states': ['A CUENTA', 'IMPUTADO', 'PENDIENT']},
    {'cod': 'AMEB00', 'name': 'A.M.E.B.P.B.A', 'rows': 6, 'net': 599958.15, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'AMTA00', 'name': 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 'rows': 15, 'net': 5505492.96, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'ARGUS1', 'name': 'CAMPORA MARCELA VICTORIA', 'rows': 4, 'net': 1496124.95, 'states': ['PENDIENT']},
    {'cod': 'ASOC01', 'name': 'ASOC.MEDICA DE LOMAS DE ZAMORA', 'rows': 1, 'net': -1473.25, 'states': ['A CUENTA']},
    {'cod': 'ASOC07', 'name': 'ASOC. MUTUAL FARBIO DE FARMACEUTICOS Y BIOQUIM.', 'rows': 1, 'net': -4952.81, 'states': ['A CUENTA']},
    {'cod': 'ASOC09', 'name': 'ASOC. COOP. HOSP. Z. ESP. DR NOEL H SBARRA', 'rows': 1, 'net': 1114851.0, 'states': ['PENDIENT']},
    {'cod': 'ASOC10', 'name': 'OBRA SOCIAL SERVICIOS SOCIALES BANCARIOS', 'rows': 20, 'net': 17567754.57, 'states': ['IMPUTADO', 'PENDIENT']},
    {'cod': 'ASOC14', 'name': 'MUTUAL CLINICA SANTA ROSA', 'rows': 5, 'net': 3603301.31, 'states': ['PENDIENT']},
    {'cod': 'BARR01', 'name': 'BARRERA GUSTAVO DANIEL - ASTEQ', 'rows': 6, 'net': 1903908.69, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'BASA', 'name': 'BUENOS AIRES SERVICIOS DE SALUD BASA S.A. UTE', 'rows': 20, 'net': 12938310.34, 'states': ['PENDIENT']},
    {'cod': 'BELTRA', 'name': 'FUNDACION FRAY LUIS BELTRAN', 'rows': 20, 'net': 16622773.97, 'states': ['PENDIENT']},
    {'cod': 'BIOA02', 'name': 'BIOANALITICA HY 3699 S. A.', 'rows': 2, 'net': 1227549.38, 'states': ['PENDIENT']},
    {'cod': 'BIOCIE', 'name': 'BIOCIEN SRL', 'rows': 1, 'net': 825156.25, 'states': ['PENDIENT']},
    {'cod': 'CEMEPL', 'name': 'CEMEPLA S A', 'rows': 6, 'net': 2265418.6, 'states': ['A CUENTA', 'IMPUTADO', 'PENDIENT']},
    {'cod': 'CEMIC', 'name': 'CENTRO DE EDUCACION MEDICA E INVESTIGACIONES CLINICAS "NORBE', 'rows': 2, 'net': 134454.04, 'states': ['PENDIENT']},
    {'cod': 'CENI00', 'name': 'CENI S.A.', 'rows': 10, 'net': 3679384.03, 'states': ['A CUENTA', 'IMPUTADO', 'PENDIENT']},
    {'cod': 'CENT01', 'name': 'CENTRO VETERINARIO DE DERIVACIONES SRL', 'rows': 1, 'net': -49083.65, 'states': ['A CUENTA']},
    {'cod': 'CENTRO', 'name': 'CENTROMET S A', 'rows': 3, 'net': 2217619.03, 'states': ['PENDIENT']},
    {'cod': 'CHURRU', 'name': 'SUPERINTENDENCIA DE BIENESTAR POLICIA FEDERAL ARGENTINA', 'rows': 1, 'net': 9340000.0, 'states': ['PENDIENT']},
    {'cod': 'CIAIND', 'name': 'CIA INDUSTRIAL CERVECERA S A', 'rows': 1, 'net': -77875.56, 'states': ['A CUENTA']},
    {'cod': 'CIBIC', 'name': 'CIBIC CENTRO DE DIAGNOSTICO MEDICO DE ALTA COMPLEJIDAD S A', 'rows': 1, 'net': -63428.67, 'states': ['A CUENTA']},
    {'cod': 'CLIN09', 'name': 'JESUS SALGUEIRO SAN MARTIN', 'rows': 5, 'net': 2669560.86, 'states': ['PENDIENT']},
    {'cod': 'CLIN11', 'name': 'CLINICA BOEDO SOCIEDAD DE RESPONSABILIDAD LIMITADA', 'rows': 2, 'net': -4623.73, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'CLIN12', 'name': 'CLINICA DIM RIVADAVIA S.A.', 'rows': 8, 'net': 5327999.26, 'states': ['PENDIENT']},
    {'cod': 'CLIN14', 'name': 'CLINICA CRUZ CELESTE S.A.C.Y.M.', 'rows': 1, 'net': -5562.82, 'states': ['A CUENTA']},
    {'cod': 'CLIN15', 'name': 'OLAZABAL 319 S.A.', 'rows': 3, 'net': 4302763.33, 'states': ['PENDIENT']},
    {'cod': 'CLIN16', 'name': 'CLINICA PRIVADA SAN MARCOS S.A.', 'rows': 3, 'net': 2691222.87, 'states': ['PENDIENT']},
    {'cod': 'CLIN22', 'name': 'CLINICA DEL NIÑO DE QUILMES S.A.', 'rows': 7, 'net': 2748667.64, 'states': ['PENDIENT']},
    {'cod': 'CLIN23', 'name': 'CLINICA FLORES S A', 'rows': 1, 'net': -34600.0, 'states': ['A CUENTA']},
    {'cod': 'CLIN31', 'name': 'CLINICA PRIVADA RANELAGH SA', 'rows': 7, 'net': 3833589.58, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'CLIN34', 'name': 'N.C.N. NUEVA CLINICA DEL NIÑO DE LA PLATA SA', 'rows': 3, 'net': 864655.3, 'states': ['PENDIENT']},
    {'cod': 'CLIN35', 'name': 'CLIMO SA', 'rows': 13, 'net': 22815616.29, 'states': ['PENDIENT']},
    {'cod': 'CLIN36', 'name': 'CLINICA GUEMES SOCIEDAD ANONIMA', 'rows': 1, 'net': 6079.73, 'states': ['PENDIENT']},
    {'cod': 'CLIN39', 'name': 'TFM-BIOQS S R L', 'rows': 9, 'net': 4880250.37, 'states': ['IMPUTADO', 'PENDIENT']},
    {'cod': 'CMINSU', 'name': 'C M INSUMOS Y SISTEMAS S.R.L.', 'rows': 2, 'net': 479865.62, 'states': ['PENDIENT']},
    {'cod': 'CRUZ00', 'name': 'CRUZ BLANCA DEL SUR LANUS S.R.L.', 'rows': 1, 'net': -2323.09, 'states': ['A CUENTA']},
    {'cod': 'DELA00', 'name': 'DE LA CANAL ADRIANA SANDRA', 'rows': 2, 'net': -7031.65, 'states': ['A CUENTA']},
    {'cod': 'DGS00', 'name': 'CONTADURIA GENERAL DEL EJERCITO', 'rows': 1, 'net': -100.0, 'states': ['A CUENTA']},
    {'cod': 'DIAG00', 'name': 'DIAGNOSTICO INTEGRAL BIOQUIMICO S A', 'rows': 11, 'net': 5566615.08, 'states': ['PENDIENT']},
    {'cod': 'DIAG01', 'name': 'DIAGNOSTICO BELGRANO SRL', 'rows': 3, 'net': 1033688.82, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'DIAG02', 'name': 'DIAGNOSTICO BIOQUIMICO DEL OESTE S R L', 'rows': 2, 'net': 757676.57, 'states': ['PENDIENT']},
    {'cod': 'DIAG04', 'name': 'PUCCI JORGE EDUARDO ROBERT', 'rows': 16, 'net': 5090509.81, 'states': ['IMPUTADO', 'PENDIENT']},
    {'cod': 'DIAP00', 'name': 'EIRAS DIEGO FERNANDO', 'rows': 3, 'net': 2463533.81, 'states': ['PENDIENT']},
    {'cod': 'DIME01', 'name': 'CENTRO MEDICO ESPORA S.A.', 'rows': 6, 'net': 887208.68, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'DIVI00', 'name': 'DIVISION BIOQUIMICA', 'rows': 23, 'net': 24908767.18, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'DNM 00', 'name': 'DNM FARMA', 'rows': 1, 'net': -0.03, 'states': ['A CUENTA']},
    {'cod': 'DOCTUS', 'name': 'DOCTUS DIAGNOSTICO S.R.L.', 'rows': 7, 'net': -17415.23, 'states': ['A CUENTA']},
    {'cod': 'DROG02', 'name': 'DROGUERIA RIBERA DEL PARANA S.A.', 'rows': 7, 'net': 6447552.9, 'states': ['A CUENTA', 'IMPUTADO', 'PENDIENT']},
    {'cod': 'DUPU00', 'name': 'INST. DUPUYTREN DE TRAUMAT. Y ORTOP. S.A.', 'rows': 1, 'net': -8609.15, 'states': ['A CUENTA']},
    {'cod': 'ECHE00', 'name': 'MUNICIPALIDAD DE ESTEBAN ECHEVERRIA', 'rows': 7, 'net': 9240562.0, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'ELEA', 'name': 'LABORATORIO ELEA PHOENIX S A', 'rows': 1, 'net': 1744371.09, 'states': ['PENDIENT']},
    {'cod': 'ERIC00', 'name': 'PITCHON ERIC VERNON', 'rows': 4, 'net': 293613.8, 'states': ['IMPUTADO', 'PENDIENT']},
    {'cod': 'ESPA00', 'name': 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'rows': 24, 'net': 14258468.56, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'ESPA02', 'name': 'ASOC. ESP. DE SOC. MUTUOS DE COM. RIVADAVIA', 'rows': 1, 'net': 9837037.14, 'states': ['PENDIENT']},
    {'cod': 'EURO00', 'name': 'EURO SWISS S.A.', 'rows': 1, 'net': -48612.5, 'states': ['A CUENTA']},
    {'cod': 'EVIT00', 'name': 'HOSP. INT. AGUDOS. EVITA', 'rows': 1, 'net': 304565.25, 'states': ['PENDIENT']},
    {'cod': 'FACU01', 'name': 'UNIVERSIDAD DE BUENOS AIRES (FACULTAD DE CS. VET.)', 'rows': 3, 'net': 387912.14, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'FARM03', 'name': 'HELIOS SALUD SA', 'rows': 2, 'net': 1824922.45, 'states': ['PENDIENT']},
    {'cod': 'FARM07', 'name': 'ALVAREZ BETINA EVELIN', 'rows': 3, 'net': 3195192.0, 'states': ['PENDIENT']},
    {'cod': 'FAST00', 'name': 'BRUZZESE ANTHONY', 'rows': 1, 'net': 5203.0, 'states': ['PENDIENT']},
    {'cod': 'FERNAD', 'name': 'FERNANDEZ NILDA IRIS', 'rows': 1, 'net': -1.2, 'states': ['A CUENTA']},
    {'cod': 'FIOR00', 'name': 'HOSP. INT. GRAL. DR. PEDRO FIORITO', 'rows': 1, 'net': 330492.8, 'states': ['PENDIENT']},
    {'cod': 'FREN00', 'name': 'LABORATORIO FRENCH S.A.', 'rows': 10, 'net': 18039923.64, 'states': ['PENDIENT']},
    {'cod': 'FUER00', 'name': 'FUERZA AEREA ARGENTINA', 'rows': 1, 'net': 319101.08, 'states': ['PENDIENT']},
    {'cod': 'FUER04', 'name': 'FUERZA AEREA ARGENTINA', 'rows': 1, 'net': 5692492.56, 'states': ['PENDIENT']},
    {'cod': 'FUND10', 'name': 'FUND.INST.QUIRURGICO DEL CALLAO', 'rows': 12, 'net': 15125774.05, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'FUND17', 'name': 'FUNDACION SANIDAD NAVAL ARGENTINA', 'rows': 3, 'net': -13800.0, 'states': ['IMPUTADO']},
    {'cod': 'FUND22', 'name': 'FUND. FAVALORO PARA LA DOCENCIA E INVEST. MEDICA', 'rows': 11, 'net': 14996533.5, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'FUND23', 'name': 'FUNDACION HEMATOLOGICA SARMIENTO', 'rows': 1, 'net': 1538507.0, 'states': ['PENDIENT']},
    {'cod': 'FUND24', 'name': 'FUNDACION SANIDAD EJERCITO ARGENTINO', 'rows': 1, 'net': 1153656.93, 'states': ['PENDIENT']},
    {'cod': 'FUND36', 'name': 'FUNDACION PREVENTAE PARA EL ESTUDIO E INVESTIGACION DEL CANC', 'rows': 1, 'net': 333568.21, 'states': ['PENDIENT']},
    {'cod': 'GCABA', 'name': 'GOBIERNO DE LA CIUDAD DE BUENOS AIRES', 'rows': 2, 'net': 189846600.0, 'states': ['PENDIENT']},
    {'cod': 'GEND02', 'name': 'GENDARMERIA NACIONAL', 'rows': 1, 'net': 110000.0, 'states': ['PENDIENT']},
    {'cod': 'GERE00', 'name': 'GERENCIAMIENTO HOSPITALARIO S.A.', 'rows': 2, 'net': 2091936.16, 'states': ['PENDIENT']},
    {'cod': 'GLOBAL', 'name': 'GLOBAL MEDICA S. A.', 'rows': 3, 'net': 1589422.35, 'states': ['PENDIENT']},
    {'cod': 'GRAL00', 'name': 'MUNICIPALIDAD DE GRAL.BELGRANO', 'rows': 7, 'net': 6771283.17, 'states': ['PENDIENT']},
    {'cod': 'GRUP00', 'name': 'GRUPO PEDIATRICO S.A.', 'rows': 3, 'net': -143748.0, 'states': ['IMPUTADO']},
    {'cod': 'GRUP01', 'name': 'GRUPO GAMMA S.A.', 'rows': 1, 'net': -25613.28, 'states': ['A CUENTA']},
    {'cod': 'GRUP03', 'name': 'GRUPO DIAGNOSTICO S.R.L.', 'rows': 1, 'net': -34880.67, 'states': ['A CUENTA']},
    {'cod': 'HANSEN', 'name': 'HANSEN RODRIGUEZ SILVINA', 'rows': 3, 'net': 587310.38, 'states': ['IMPUTADO', 'PENDIENT']},
    {'cod': 'HOS101', 'name': 'Hospital Cecilia Grierson Guernica', 'rows': 1, 'net': 1429363.0, 'states': ['PENDIENT']},
    {'cod': 'HOS102', 'name': 'HOSP. D. I. G. A. SIMPLEMENTE EVITA', 'rows': 1, 'net': 2222904.0, 'states': ['PENDIENT']},
    {'cod': 'HOS105', 'name': 'HOSP. MUNIC. GRAL. EUSTOQUIO DIAZ VELEZ', 'rows': 1, 'net': 773093.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP00', 'name': 'FUNDACION MEDICA DE MAR DEL PLATA', 'rows': 3, 'net': 3978073.98, 'states': ['PENDIENT']},
    {'cod': 'HOSP14', 'name': 'HOSP.DE ALTA COMP.EN RED EL CRUCE', 'rows': 2, 'net': 28799255.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP17', 'name': 'HOSP. Z. G. A. EVITA PUEBLO', 'rows': 2, 'net': 2026481.46, 'states': ['PENDIENT']},
    {'cod': 'HOSP18', 'name': 'HOSP.Z.G.A..ALBERTO EURNEKIAN (EX M.T.DE CALCUTA)', 'rows': 3, 'net': 1760753.5, 'states': ['PENDIENT']},
    {'cod': 'HOSP19', 'name': 'HOSPITAL PRESIDENTE PERON', 'rows': 1, 'net': 1782140.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP22', 'name': 'HOSP. INT. GEN. DE AGUDOS LUISA C. GANDULFO', 'rows': 2, 'net': 866546.18, 'states': ['PENDIENT']},
    {'cod': 'HOSP25', 'name': 'HOSPITAL JOSE MARIA GOMENDIO ENTE MUNICIPAL DESCENTRALIZADO', 'rows': 3, 'net': 3088932.36, 'states': ['PENDIENT']},
    {'cod': 'HOSP26', 'name': 'HOSPITAL ITALIANO DE LA PLATA ASOCIACIONDE SOCORROS MUTUOS Y', 'rows': 36, 'net': 24308446.0, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'HOSP30', 'name': 'HOSP. DR. ABEL ZUBIZARRETA', 'rows': 2, 'net': 496256.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP32', 'name': 'HOSP. DR. ALEJANDRO KORN', 'rows': 3, 'net': 4048230.55, 'states': ['PENDIENT']},
    {'cod': 'HOSP33', 'name': 'HOSP. Z. GRAL. DE AG. MARIO V. LARRAIN', 'rows': 1, 'net': 50191.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP34', 'name': 'HOSP. DESC. ZONAL GRAL MARIANO Y LUCIANO DE LA VEGA', 'rows': 2, 'net': 10424847.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP35', 'name': 'H.G.A. Dr. Teodoro Álvarez', 'rows': 3, 'net': 3780075.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP36', 'name': 'HOSPITAL PROV. GRAL. M. BELGRANO', 'rows': 1, 'net': 978334.9, 'states': ['PENDIENT']},
    {'cod': 'HOSP39', 'name': 'HOSPITAL DR. CARLOS BOCALANDRO', 'rows': 2, 'net': 1099716.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP42', 'name': 'HOSP. ZONAL ESP. DR. NOEL H. SBARRA', 'rows': 1, 'net': 301146.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP44', 'name': 'HOSP. DE AG. J. MARIA PENNA', 'rows': 5, 'net': 37892814.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP46', 'name': 'H.I.E.A. CRONICOS SAN JUAN DE DIOS', 'rows': 2, 'net': 648638.5, 'states': ['PENDIENT']},
    {'cod': 'HOSP48', 'name': 'H. Z. A. G. D. MERCANTE', 'rows': 1, 'net': 1204584.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP49', 'name': 'HOSPITAL DR. HORACIO CESTINO', 'rows': 1, 'net': 3612475.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP62', 'name': 'HOSPITAL ZONAL ALVEAR', 'rows': 2, 'net': 3273256.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP63', 'name': 'H. G. A. J. M. RAMOS MEJIA', 'rows': 1, 'net': 904650.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP64', 'name': 'H.Z.G.A. NARCISO LOPEZ', 'rows': 1, 'net': 27850.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP71', 'name': 'HOSPITAL BRITANICO DE BUENOS AIRES ASOCIACION CIVIL', 'rows': 3, 'net': 722089.42, 'states': ['PENDIENT']},
    {'cod': 'HOSP72', 'name': 'HTAL. COSME ARGERICH', 'rows': 2, 'net': 1621486.4, 'states': ['PENDIENT']},
    {'cod': 'HOSP75', 'name': 'HTAL. IGNACIO PIROVANO', 'rows': 3, 'net': 1115625.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP76', 'name': 'HOSPITAL RICARDO GUTIERREZ', 'rows': 1, 'net': 1068520.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP77', 'name': 'ESTADO MAYOR GENERAL DE LA ARMADA', 'rows': 1, 'net': 434906.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP78', 'name': 'HTAL. CARLOS G. DURAND', 'rows': 4, 'net': 1273650.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP81', 'name': 'HOSP. DE REHAB. MANUEL ROCCA', 'rows': 3, 'net': 682650.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP89', 'name': 'HOSP. DONACION FRANCISCO SANTOJANNI', 'rows': 2, 'net': 50938.1, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'HOSP90', 'name': 'SOC. ITALIANA DE BENEFICENCIA EN BS. AS.', 'rows': 13, 'net': 14421906.4, 'states': ['PENDIENT']},
    {'cod': 'HOSP91', 'name': 'HOSPITAL ALEMAN ASOCIACION CIVIL', 'rows': 2, 'net': 1300845.7, 'states': ['PENDIENT']},
    {'cod': 'HOSP93', 'name': 'H.I.G.A. SAN MARTIN LA PLATA', 'rows': 1, 'net': 653293.44, 'states': ['PENDIENT']},
    {'cod': 'HOSP94', 'name': 'HOSP. GRAL. DE AGUDOS C. GRIERSON', 'rows': 1, 'net': 855530.0, 'states': ['PENDIENT']},
    {'cod': 'HOSP98', 'name': 'H.I.G.A. DR. LUCIO V. MELENDEZ', 'rows': 1, 'net': 1580510.0, 'states': ['PENDIENT']},
    {'cod': 'IARA00', 'name': 'I.A.R.A.I. S.A.', 'rows': 61, 'net': 92506041.75, 'states': ['PENDIENT']},
    {'cod': 'ICNA00', 'name': 'ICNA S.A.', 'rows': 3, 'net': -131606.31, 'states': ['IMPUTADO']},
    {'cod': 'IMAC', 'name': 'C P N SOCIEDAD ANONIMA', 'rows': 3, 'net': 1511240.31, 'states': ['PENDIENT']},
    {'cod': 'IMAG00', 'name': 'IMAGMED S.A.', 'rows': 1, 'net': 336717.81, 'states': ['PENDIENT']},
    {'cod': 'INDE00', 'name': 'CLINICA INDEPENDENCIA S.A.', 'rows': 1, 'net': 217579.09, 'states': ['PENDIENT']},
    {'cod': 'INST01', 'name': 'INSTITUTO MEDICO CONSTITUYENTES', 'rows': 22, 'net': 827684.41, 'states': ['PENDIENT']},
    {'cod': 'INST03', 'name': 'INSTITUTOS MEDICOS S.A.', 'rows': 10, 'net': 3835752.09, 'states': ['PENDIENT']},
    {'cod': 'INST07', 'name': 'INST ARG DE RIÑON Y TRANSPLANTE SA', 'rows': 3, 'net': 7856.1, 'states': ['IMPUTADO']},
    {'cod': 'INST09', 'name': 'INST. MEDICO ARG. DE REHABILITACION S R L', 'rows': 5, 'net': 2081631.95, 'states': ['IMPUTADO', 'PENDIENT']},
    {'cod': 'INST14', 'name': 'INSTITUTO MEDICO PLATENSE S.A.', 'rows': 1, 'net': 1449810.96, 'states': ['PENDIENT']},
    {'cod': 'INST15', 'name': 'INSTITUTO PANAMERICANO DE SALUD S.A.', 'rows': 7, 'net': 6120258.53, 'states': ['A CUENTA', 'IMPUTADO', 'PENDIENT']},
    {'cod': 'INSU00', 'name': 'INSUMOS COGHLAND S.R.L.', 'rows': 12, 'net': -0.0, 'states': ['A CUENTA']},
    {'cod': 'IPENS1', 'name': 'I P E N S A', 'rows': 2, 'net': 542953.04, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'IRIA00', 'name': 'H. Z. G. A. ISIDORO G IRIARTE', 'rows': 2, 'net': 563735.0, 'states': ['PENDIENT']},
    {'cod': 'ISADE', 'name': 'ISADE S.R.L.', 'rows': 1, 'net': -895.53, 'states': ['A CUENTA']},
    {'cod': 'JUNC00', 'name': 'SANATORIO JUNCAL S.A.', 'rows': 5, 'net': 4610484.67, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'LABLAB', 'name': 'OSZLAK PABLO', 'rows': 1, 'net': 178041.18, 'states': ['PENDIENT']},
    {'cod': 'LABN00', 'name': 'LAB-NET BIOQ.ACREDITADA S.R.L.', 'rows': 1, 'net': 1011622.98, 'states': ['PENDIENT']},
    {'cod': 'LABO02', 'name': 'LABORATORIOS DRAS.SGARBI Y RISSO SOCIEDAD SIMPLE', 'rows': 1, 'net': 420133.31, 'states': ['PENDIENT']},
    {'cod': 'LABO08', 'name': 'DE LA TORRE MARIA KARINA', 'rows': 4, 'net': 4763461.17, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'LABO11', 'name': 'LABORATORIO DE MEDICINA SA', 'rows': 18, 'net': 22318490.71, 'states': ['PENDIENT']},
    {'cod': 'LABO12', 'name': 'LABORATORIO DOMECQ Y LAFAGE SA', 'rows': 1, 'net': 658240.0, 'states': ['PENDIENT']},
    {'cod': 'LABO13', 'name': 'LAB. BIOMEDICO DR RAPELA S A', 'rows': 9, 'net': 5324918.69, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'LABO16', 'name': 'LABORATORIO HIDALGO S A', 'rows': 7, 'net': 10243829.78, 'states': ['PENDIENT']},
    {'cod': 'LABO18', 'name': 'DIAGNOS S.R.L.', 'rows': 1, 'net': 407859.06, 'states': ['PENDIENT']},
    {'cod': 'LABO25', 'name': 'LABORATORIOS VALMAX SOCIEDAD ANONIMA', 'rows': 1, 'net': -84653.37, 'states': ['A CUENTA']},
    {'cod': 'LABO27', 'name': 'DEFELIPPO MIRIAM GRACIELA', 'rows': 7, 'net': 6413621.9, 'states': ['PENDIENT']},
    {'cod': 'LABO28', 'name': 'LABORATORIO MANTEL S.A.', 'rows': 15, 'net': 12252311.67, 'states': ['PENDIENT']},
    {'cod': 'LABO44', 'name': 'CIENTIFICA PARQUE CENTENARIO SRL', 'rows': 2, 'net': 1464211.25, 'states': ['PENDIENT']},
    {'cod': 'LABO47', 'name': 'PUSINERI VALERIA EDITH', 'rows': 4, 'net': 1214557.49, 'states': ['IMPUTADO', 'PENDIENT']},
    {'cod': 'LABO55', 'name': 'BOMBICINO FERNANDO HECTOR', 'rows': 7, 'net': 5307830.14, 'states': ['PENDIENT']},
    {'cod': 'LABO61', 'name': 'GRAMON MILLET  S.A.', 'rows': 1, 'net': 3509699.38, 'states': ['PENDIENT']},
    {'cod': 'LABO62', 'name': 'ADROGUE IMAGENES S.R.L.', 'rows': 4, 'net': 6867929.02, 'states': ['PENDIENT']},
    {'cod': 'LACO01', 'name': 'MUNICIPALIDAD DE LA COSTA', 'rows': 20, 'net': 547994219.73, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'LOS 00', 'name': 'CLINICA MODELO LOS CEDROS S.A.', 'rows': 11, 'net': 259153.6, 'states': ['A CUENTA', 'IMPUTADO']},
    {'cod': 'LOSC01', 'name': 'CLINICA LOS CEDROS DE TAPIALES S.A', 'rows': 17, 'net': 21365893.2, 'states': ['PENDIENT']},
    {'cod': 'LUDO00', 'name': 'HOSPITAL DE NIÑOS SOR MARIA LUDOVICA', 'rows': 2, 'net': 617500.0, 'states': ['PENDIENT']},
    {'cod': 'LUMA00', 'name': 'DROGUERIA LUMA S.A.', 'rows': 19, 'net': -3004689.33, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'MARI00', 'name': 'SANATORIO PRIVADO MARIANO ACOSTA S.A.', 'rows': 3, 'net': 690688.65, 'states': ['PENDIENT']},
    {'cod': 'MARP01', 'name': 'MARPAMA S.A.', 'rows': 12, 'net': 4922530.51, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'MARZ00', 'name': 'ENTE DESCENTRALIZADO HOSP.A.MARZETTI', 'rows': 1, 'net': 1252652.44, 'states': ['PENDIENT']},
    {'cod': 'MATE00', 'name': 'MATERNOS S.R.L.', 'rows': 3, 'net': -136272.78, 'states': ['A CUENTA']},
    {'cod': 'MEDA00', 'name': 'INSTITUTO MEDAM S.R.L.', 'rows': 6, 'net': 2050474.37, 'states': ['PENDIENT']},
    {'cod': 'MEDI00', 'name': 'MEDICA-TEC S.R.L.', 'rows': 1, 'net': -32.78, 'states': ['A CUENTA']},
    {'cod': 'MEDI01', 'name': 'MEDICINA CATAN SOCIEDAD ANONIMA', 'rows': 4, 'net': 1194939.88, 'states': ['PENDIENT']},
    {'cod': 'MEDI03', 'name': 'MEDICINA INTEGRAL FITZ ROY S.A.', 'rows': 1, 'net': 8842061.69, 'states': ['PENDIENT']},
    {'cod': 'MILI00', 'name': 'CONTADURIA GENERAL DEL EJERCITO', 'rows': 11, 'net': 35081947.0, 'states': ['PENDIENT']},
    {'cod': 'MODE00', 'name': 'SANATORIO MODELO QUILMES S.A.', 'rows': 1, 'net': 1534330.24, 'states': ['PENDIENT']},
    {'cod': 'MUNI00', 'name': 'MUNICIPALIDAD DE ROJAS', 'rows': 22, 'net': 174191128.24, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'MUNI01', 'name': 'MUNICIPALIDAD DE SAN ISIDRO', 'rows': 7, 'net': 154694187.0, 'states': ['PENDIENT']},
    {'cod': 'MUNI12', 'name': 'MUNICIPALIDAD DE ROQUE PEREZ', 'rows': 1, 'net': 1718740.86, 'states': ['PENDIENT']},
    {'cod': 'MUNI15', 'name': 'MUNICIPALIDAD DE CAÑUELAS', 'rows': 13, 'net': 7974601.27, 'states': ['A CUENTA', 'IMPUTADO', 'PENDIENT']},
    {'cod': 'MUNI16', 'name': 'MUNICIPALIDAD PARTIDO 3 DE FEBRERO', 'rows': 5, 'net': 16219660.0, 'states': ['PENDIENT']},
    {'cod': 'MUNI18', 'name': 'MUNICIPALIDAD DE CHIVILCOY', 'rows': 4, 'net': 8244559.31, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'MUNI19', 'name': 'MUNICIPALIDAD DE ARRECIFES', 'rows': 1, 'net': -6389.46, 'states': ['A CUENTA']},
    {'cod': 'MUNI20', 'name': 'MUNICIPALIDAD DE LINCOLN', 'rows': 1, 'net': -0.99, 'states': ['A CUENTA']},
    {'cod': 'MUNI21', 'name': 'MUNICIPALIDAD DE MARCOS PAZ', 'rows': 12, 'net': 5941553.34, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'MUNI22', 'name': 'MUNICIPALIDAD DE CHACABUCO', 'rows': 8, 'net': 14334881.4, 'states': ['PENDIENT']},
    {'cod': 'MUNI25', 'name': 'MUNICIPALIDAD DE GENERAL ALVEAR', 'rows': 5, 'net': 1669766.41, 'states': ['PENDIENT']},
    {'cod': 'MUNI26', 'name': 'MUNICIPALIDAD DE LA MATANZA', 'rows': 8, 'net': 1494538.5, 'states': ['PENDIENT']},
    {'cod': 'MUNI27', 'name': 'MUNICIPALIDAD DE LA PLATA', 'rows': 5, 'net': 54165400.0, 'states': ['PENDIENT']},
    {'cod': 'MUNI28', 'name': 'MUNICIPALIDAD DE QUILMES', 'rows': 11, 'net': 110953399.0, 'states': ['IMPUTADO', 'PENDIENT']},
    {'cod': 'MUNI29', 'name': 'MUNICIPALIDAD DE GENERAL LAVALLE', 'rows': 1, 'net': -958.32, 'states': ['A CUENTA']},
    {'cod': 'MUNI30', 'name': 'MUNICIPALIDAD DE BRANDSEN', 'rows': 1, 'net': 168282.0, 'states': ['PENDIENT']},
    {'cod': 'MUNI32', 'name': 'MUNICIPALIDAD DE ITUZAINGO', 'rows': 4, 'net': 1459858.0, 'states': ['PENDIENT']},
    {'cod': 'MUNI36', 'name': 'MUNICIPALIDAD DE VEINTICINCO DE MAYO', 'rows': 3, 'net': 3339522.54, 'states': ['PENDIENT']},
    {'cod': 'MUNI37', 'name': 'MUNICIPALIDAD DE FLORENCIO VARELA', 'rows': 3, 'net': 236894596.0, 'states': ['PENDIENT']},
    {'cod': 'MUNI40', 'name': 'MUNICIPALIDAD DE PINAMAR', 'rows': 2, 'net': 961572.0, 'states': ['PENDIENT']},
    {'cod': 'NEFROM', 'name': 'NEFROMAT S A', 'rows': 1, 'net': 972382.18, 'states': ['PENDIENT']},
    {'cod': 'NUES00', 'name': 'HOSP.PRIV.NUESTRA SRA.DE LA MERCED SA', 'rows': 2, 'net': 2574149.31, 'states': ['PENDIENT']},
    {'cod': 'OBRA00', 'name': 'OBRA SOCIAL DEL PERSONAL GRAFICO', 'rows': 10, 'net': 1686502.92, 'states': ['IMPUTADO', 'PENDIENT']},
    {'cod': 'OBRA01', 'name': 'OBRA SOCIAL DE LA CIUDAD DE BUENOS AIRES', 'rows': 25, 'net': 101021100.62, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'OMSA00', 'name': 'ORGANIZACION MEDICA S.A.', 'rows': 3, 'net': 994956.65, 'states': ['PENDIENT']},
    {'cod': 'OSPA00', 'name': 'O.S.P.A.C.A.', 'rows': 22, 'net': 30538583.22, 'states': ['A CUENTA', 'IMPUTADO', 'PENDIENT']},
    {'cod': 'OSPE00', 'name': 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 'rows': 38, 'net': 266133468.91, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'POLI01', 'name': 'POLICLINICO GUERNICA S.A.', 'rows': 4, 'net': 1304486.44, 'states': ['PENDIENT']},
    {'cod': 'POSADA', 'name': 'HOSP. NAC. PROF. ALEJANDRO POSADAS', 'rows': 2, 'net': 4247063.04, 'states': ['PENDIENT']},
    {'cod': 'PRES01', 'name': 'PRESTACIONES DE EXCELENCIA S.A.', 'rows': 4, 'net': 6769967.47, 'states': ['PENDIENT']},
    {'cod': 'PROV01', 'name': 'SOMED S.A.', 'rows': 7, 'net': 2782538.85, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'RGA', 'name': 'RGA CONSULAB SRL', 'rows': 2, 'net': 200764.08, 'states': ['PENDIENT']},
    {'cod': 'ROSS00', 'name': 'ROSSI GUILLERMO', 'rows': 2, 'net': 6812814.57, 'states': ['PENDIENT']},
    {'cod': 'ROSS01', 'name': 'ENRIQUE MARTIN ROSSI S A', 'rows': 3, 'net': 1366001.35, 'states': ['PENDIENT']},
    {'cod': 'ROSS02', 'name': 'LABORATORIO BIO ROSSI', 'rows': 1, 'net': 178041.18, 'states': ['PENDIENT']},
    {'cod': 'SABERN', 'name': 'SANATORIO BERNAL SOCIEDAD DE RESPONSABILIDAD LIMITADA', 'rows': 2, 'net': 561798.99, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'SAGRAD', 'name': 'ATENCION AMBULATORIA SA', 'rows': 7, 'net': 4200155.34, 'states': ['PENDIENT']},
    {'cod': 'SANA08', 'name': 'SANATORIO 24 DE SEPTIEMBRE S.A.', 'rows': 2, 'net': -8886.4, 'states': ['A CUENTA']},
    {'cod': 'SANA17', 'name': 'SANATORIO ARGENTINO DEL PLATA S.A.', 'rows': 1, 'net': -6794.88, 'states': ['A CUENTA']},
    {'cod': 'SANA18', 'name': 'SANATORIO MODELO DE CASEROS S A', 'rows': 1, 'net': 748873.13, 'states': ['PENDIENT']},
    {'cod': 'SANA19', 'name': 'SANAT. NTRA. SEÑORA DEL PILAR S A', 'rows': 3, 'net': 931334.71, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'SANA20', 'name': 'SILVER CROSS AMERICA INC. S.A.', 'rows': 2, 'net': 4369655.62, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'SANA21', 'name': 'GALENO ARGENTINA S.A.', 'rows': 1, 'net': 980194.95, 'states': ['PENDIENT']},
    {'cod': 'SANA22', 'name': 'MICROCLIN SH DE CARLOS VAY Y ROXANA CITTADINI', 'rows': 1, 'net': 74952.82, 'states': ['PENDIENT']},
    {'cod': 'SANA27', 'name': 'SANTAMARIA S.A.S', 'rows': 7, 'net': 12379181.3, 'states': ['PENDIENT']},
    {'cod': 'SANJ00', 'name': 'CASA HOSPITAL SAN JUAN DE DIOS', 'rows': 5, 'net': 6003742.34, 'states': ['PENDIENT']},
    {'cod': 'SANJ01', 'name': 'PRESTACIONES MEDICAS SAN JUAN BAUTISTA S.A.', 'rows': 6, 'net': 135076.29, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'SELF00', 'name': 'SELFOX S.A.', 'rows': 1, 'net': -0.02, 'states': ['A CUENTA']},
    {'cod': 'SIAT', 'name': 'SIAT SOCIEDAD ANONIMA', 'rows': 4, 'net': 2046806.5, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'SICO00', 'name': 'SICOMED S.A.', 'rows': 6, 'net': 2926074.82, 'states': ['PENDIENT']},
    {'cod': 'SIDE01', 'name': 'SIDERCA SAIC', 'rows': 1, 'net': 93677.24, 'states': ['PENDIENT']},
    {'cod': 'SIDE02', 'name': 'METALMECANICA SA', 'rows': 2, 'net': 5384424.95, 'states': ['PENDIENT']},
    {'cod': 'SIPR00', 'name': 'SIPROTEC SA', 'rows': 1, 'net': -13692.36, 'states': ['A CUENTA']},
    {'cod': 'SIST01', 'name': 'DROGUERIA SISTMEDICAL S.R.L.', 'rows': 1, 'net': 244653.5, 'states': ['PENDIENT']},
    {'cod': 'SIST03', 'name': 'SISTEMA INTEGRADO DE SALUD PUBLICA', 'rows': 7, 'net': 6771996.0, 'states': ['A CUENTA', 'PENDIENT']},
    {'cod': 'SUTERH', 'name': 'SINDICATO UNICO DE TRABAJADORES DE EDIFICIOS DE RENTA Y HORI', 'rows': 2, 'net': 9791906.0, 'states': ['PENDIENT']},
    {'cod': 'TANGO', 'name': 'TANGO SUPPLIER S.R.L.', 'rows': 2, 'net': 0.0, 'states': ['A CUENTA']},
    {'cod': 'TELE00', 'name': 'TELECO S.A.', 'rows': 36, 'net': 9381308.91, 'states': ['IMPUTADO', 'PENDIENT']},
    {'cod': 'TRAN00', 'name': 'TRANSPORTADORA DE GAS DEL NORTE S A', 'rows': 3, 'net': 822097.04, 'states': ['PENDIENT']},
    {'cod': 'TRIN00', 'name': 'EL TRINEO SA', 'rows': 2, 'net': 3216189.92, 'states': ['PENDIENT']},
    {'cod': 'TULAB', 'name': 'TULAB S.A.', 'rows': 1, 'net': -60.0, 'states': ['A CUENTA']},
    {'cod': 'UNIV03', 'name': 'UNIVERSIDAD DE BUENOS AIRES', 'rows': 2, 'net': 175731.51, 'states': ['PENDIENT']},
    {'cod': 'UNIV06', 'name': 'ASOC. CIVIL DE ESTUDIOS SUPERIORES ACES', 'rows': 1, 'net': 370007.39, 'states': ['PENDIENT']},
    {'cod': 'UNIV10', 'name': 'FUNDACION UNIVERSIDAD DE BELGRANO DR AVELINO PORTO', 'rows': 3, 'net': -21780.0, 'states': ['IMPUTADO']},
    {'cod': 'VANROS', 'name': 'ERNESTO VAN ROSSUM Y CIA SRL', 'rows': 1, 'net': 346258.53, 'states': ['PENDIENT']},
    {'cod': 'VETE00', 'name': 'KAWELL S.A.', 'rows': 5, 'net': 44564.3, 'states': ['IMPUTADO', 'PENDIENT']},
    {'cod': 'WIEN00', 'name': 'WIENER LABORATORIOS S.A.I.C.', 'rows': 4, 'net': 11880371.24, 'states': ['PENDIENT']},
    {'cod': 'ZURZ00', 'name': 'ZURZOLO JORGE ANTONIO', 'rows': 1, 'net': -8087.64, 'states': ['A CUENTA']},
]

def norm(s):
    s = (s or '').upper().strip()
    s = re.sub(r'[.,]+', ' ', s)
    s = re.sub(r'\s+', ' ', s)
    return s

Partner = env['res.partner'].with_company(company).with_context(active_test=False)
all_partners = Partner.search(['|', ('company_id', '=', False), ('company_id', '=', company.id)])
print('Total res.partner accesibles en compañía (incl. archivados): %s' % len(all_partners))
print('Partners con ref cargado: %s' % len(all_partners.filtered(lambda p: p.ref)))

by_ref = {}
by_name_norm = {}
for p in all_partners:
    if p.ref:
        by_ref.setdefault(p.ref.strip().upper(), []).append(p)
    nn = norm(p.name)
    if nn:
        by_name_norm.setdefault(nn, []).append(p)

def audit_group(label, rows, role):
    sub('%s (%s partners en Excel)' % (label, len(rows)))
    ok_ref = []
    ok_name = []
    multi = []
    missing = []
    no_vat = []
    archived = []
    for item in rows:
        cod = item['cod'].upper()
        nname = norm(item['name'])
        matches = by_ref.get(cod, [])
        via = 'ref'
        if not matches:
            matches = by_name_norm.get(nname, [])
            via = 'name'
        if not matches:
            # Búsqueda parcial por prefijo significativo (>= 10 chars)
            pref = nname[:12]
            if len(pref) >= 8:
                cand = [p for p in all_partners if norm(p.name).startswith(pref)]
                if cand:
                    matches = cand
                    via = 'prefix'
        if not matches:
            missing.append(item)
        elif len(matches) > 1:
            multi.append((item, via, matches))
        else:
            p = matches[0]
            if via == 'ref':
                ok_ref.append((item, p))
            else:
                ok_name.append((item, via, p))
            if not p.vat:
                no_vat.append((item, p))
            if not p.active:
                archived.append((item, p))

    print('  Match exacto por ref        : %s' % len(ok_ref))
    print('  Match solo por nombre/pref  : %s' % len(ok_name))
    print('  Múltiples coincidencias     : %s' % len(multi))
    print('  NO encontrados en Odoo      : %s' % len(missing))
    print('  Matcheados sin CUIT/VAT     : %s' % len(no_vat))
    print('  Matcheados archivados       : %s' % len(archived))

    if ok_name:
        print('\n  [Match por nombre/prefijo (sin ref coincidente) - primeros 40]:')
        for item, via, p in ok_name[:40]:
            print('    %-10s %-35s -> [id=%s] ref=%r name=%r vat=%r (%s)' % (
                item['cod'], item['name'][:35], p.id, p.ref, p.name, p.vat, via))
    if multi:
        print('\n  [Múltiples coincidencias - posibles duplicados]:')
        for item, via, ms in multi[:30]:
            desc = ', '.join('id=%s ref=%r name=%r vat=%r' % (m.id, m.ref, m.name, m.vat) for m in ms[:5])
            print('    %-10s %-35s (%s) -> %s' % (item['cod'], item['name'][:35], via, desc))
    if missing:
        print('\n  [NO encontrados en Odoo - primeros 60]:')
        for item in missing[:60]:
            print('    %-10s %-45s rows=%-3s net=%15.2f states=%s' % (
                item['cod'], item['name'][:45], item['rows'], item['net'], item['states']))
    if archived:
        print('\n  [Archivados que tienen saldo en Excel]:')
        for item, p in archived[:30]:
            print('    %-10s [id=%s] %s net=%15.2f' % (item['cod'], p.id, p.name, item['net']))

audit_group('PROVEEDORES (Compras)', SUPPLIERS, 'supplier')
audit_group('CLIENTES (Ventas)', CUSTOMERS, 'customer')
__EOF_AUDIT__
cat > ~/tmp/auditoria_produccion/scripts/04_auditoria_cheques_y_bancos.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 04 - Auditoría de diarios de tesorería, métodos de cheque, bancos y clientes de cheques
import re

company = get_company()
h('04 - AUDITORÍA CHEQUES, DIARIOS, BANCOS Y MÉTODOS (%s)' % company.name)

TERCEROS_CUSTOMERS = ['ASOC. MUTUAL FARBIO DE FARMACEUTICOS Y BIOQUIM.', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 'BIOCIEN SRL', 'CLINICA BOEDO SOCIEDAD DE RESPONSABILIDAD LIMITADA', 'CLINICA DEL NIÑO DE QUILMES S.A.', 'CLINICA PRIVADA SAN MARCOS S.A.', 'DE LA TORRE MARIA KARINA', 'DOCTUS DIAGNOSTICO S.R.L.', 'DROGUERIA LUMA S.A.', 'GERENCIAMIENTO HOSPITALARIO S.A.', 'GRUPO DIAGNOSTICO S.R.L.', 'INST. MEDICO ARG. DE REHABILITACION S R L', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 'MEDISTORE S.R.L.', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 'ORGANIZACION MEDICA S.A.', 'PRESTACIONES DE EXCELENCIA S.A.', 'SILVER CROSS AMERICA INC. S.A.']

XLS_BANKS = [('011', 'Banco de la Nación Argentina'), ('014', 'Banco de la Provincia de Buenos Aires'), ('017', 'Banco Francés del  Río de la Plata'), ('027', 'Banco Superville Societe Generale SA'), ('072', 'santander'), ('191', 'Banco Credicoop Coop. Ltdo.'), ('285', 'Banco Macro de Misiones SA')]

sub('Diarios bank/cash y métodos de pago (inbound / outbound)')
journals = env['account.journal'].with_company(company).search([
    ('company_id', '=', company.id),
    ('type', 'in', ['bank', 'cash']),
], order='type, id')
for j in journals:
    in_m = [(l.id, l.name, l.payment_method_id.code, l.payment_account_id.code if l.payment_account_id else None)
            for l in j.inbound_payment_method_line_ids]
    out_m = [(l.id, l.name, l.payment_method_id.code, l.payment_account_id.code if l.payment_account_id else None)
             for l in j.outbound_payment_method_line_ids]
    print('  [id=%-3s] %-8s %-40s type=%-4s bank=%s' % (
        j.id, j.code, (j.name or '')[:40], j.type, j.bank_id.name if j.bank_id else None))
    print('      inbound : %s' % in_m)
    print('      outbound: %s' % out_m)
    if has_field('account.journal', 'l10n_latam_checkbook_ids'):
        cbs = [(cb.id, cb.name, cb.type if has_field('l10n_latam.checkbook', 'type') else None)
               for cb in j.l10n_latam_checkbook_ids]
        if cbs:
            print('      checkbooks: %s' % cbs)

sub('Modelos y campos de cheques disponibles en Odoo')
for mname in ['account.payment', 'l10n_latam.check', 'l10n_latam.checkbook']:
    if mname in env:
        M = env[mname]
        fnames = sorted(f for f in M._fields if 'check' in f or 'l10n_latam' in f or f in (
            'partner_id', 'amount', 'date', 'journal_id', 'payment_method_line_id', 'payment_type', 'partner_type', 'memo', 'ref'))
        print('  Modelo %s:' % mname)
        for fn in fnames:
            fld = M._fields[fn]
            print('    %-38s %-12s req=%-5s rel=%s' % (fn, fld.type, fld.required, getattr(fld, 'comodel_name', '')))

sub('Bancos en Odoo (res.bank) vs códigos de bancos en Excel')
ar = env['res.country'].search([('code', '=', 'AR')], limit=1)
all_banks = env['res.bank'].search([])
print('  Total res.bank en Odoo: %s' % len(all_banks))
for b in all_banks[:40]:
    bic = b.bic if has_field('res.bank', 'bic') else None
    l10n_code = b.l10n_ar_code if has_field('res.bank', 'l10n_ar_code') else None
    print('    [id=%-4s] name=%-40s bic=%-10s l10n_ar_code=%s' % (b.id, (b.name or '')[:40], bic, l10n_code))
print('  Bancos requeridos por Excel terceros:')
for cb, nb in XLS_BANKS:
    print('    cod=%s | %s' % (cb, nb))

sub('Cruce de 18 clientes de Cheques de Terceros contra res.partner')
def norm(s):
    s = (s or '').upper().strip()
    s = re.sub(r'[.,]+', ' ', s)
    return re.sub(r'\s+', ' ', s)

Partner = env['res.partner'].with_company(company).with_context(active_test=False)
all_p = Partner.search(['|', ('company_id', '=', False), ('company_id', '=', company.id)])
by_name = {}
for p in all_p:
    by_name.setdefault(norm(p.name), []).append(p)

for cname in TERCEROS_CUSTOMERS:
    ms = by_name.get(norm(cname), [])
    if len(ms) == 1:
        p = ms[0]
        print('  OK  %-52s -> id=%-5s ref=%r vat=%r' % (cname[:52], p.id, p.ref, p.vat))
    elif len(ms) > 1:
        print('  DUP %-52s -> %s' % (cname[:52], [(m.id, m.ref, m.name) for m in ms]))
    else:
        pref = norm(cname)[:12]
        cand = [p for p in all_p if norm(p.name).startswith(pref)] if len(pref) >= 8 else []
        print('  MISS %-51s -> candidatos=%s' % (cname[:51], [(c.id, c.ref, c.name) for c in cand[:5]]))

sub('Prueba en memoria: crear account.payment en borrador (cheque tercero y cheque propio)')
Pay = env['account.payment'].with_company(company)
test_cust = all_p.filtered(lambda p: p.vat)[:1]
# Buscar método new_third_party_checks
in_line = env['account.payment.method.line'].search([
    ('journal_id.company_id', '=', company.id),
    ('payment_type', '=', 'inbound'),
    ('code', 'ilike', 'check'),
], limit=5)
print('  Métodos inbound con "check": %s' % [(l.id, l.journal_id.code, l.name, l.code) for l in in_line])
out_line = env['account.payment.method.line'].search([
    ('journal_id.company_id', '=', company.id),
    ('payment_type', '=', 'outbound'),
    ('code', 'ilike', 'check'),
], limit=5)
print('  Métodos outbound con "check": %s' % [(l.id, l.journal_id.code, l.name, l.code) for l in out_line])

if in_line and test_cust:
    l = in_line[0]
    pvals = {
        'payment_type': 'inbound',
        'partner_type': 'customer',
        'partner_id': test_cust.id,
        'journal_id': l.journal_id.id,
        'payment_method_line_id': l.id,
        'amount': 1000.0,
        'date': '2026-12-15',
    }
    if has_field('account.payment', 'l10n_latam_check_number'):
        pvals['l10n_latam_check_number'] = '99999999'
    if has_field('account.payment', 'l10n_latam_check_payment_date'):
        pvals['l10n_latam_check_payment_date'] = '2027-01-15'
    if has_field('account.payment', 'l10n_latam_check_bank_id') and all_banks:
        pvals['l10n_latam_check_bank_id'] = all_banks[0].id
    if has_field('account.payment', 'l10n_latam_check_issuer_vat'):
        pvals['l10n_latam_check_issuer_vat'] = test_cust.vat
    try:
        tp = Pay.create(pvals)
        print('  OK borrador cheque tercero -> id=%s state=%s name=%s' % (tp.id, tp.state, tp.name))
    except Exception as e:
        print('  ERROR borrador cheque tercero: %s' % e)
    finally:
        env.cr.rollback()

if out_line:
    l = out_line[0]
    pvals = {
        'payment_type': 'outbound',
        'partner_type': 'supplier',
        'journal_id': l.journal_id.id,
        'payment_method_line_id': l.id,
        'amount': 1000.0,
        'date': '2026-12-15',
    }
    if has_field('account.payment', 'l10n_latam_check_number'):
        pvals['l10n_latam_check_number'] = '88888888'
    if has_field('account.payment', 'l10n_latam_check_payment_date'):
        pvals['l10n_latam_check_payment_date'] = '2027-01-15'
    try:
        tp = Pay.create(pvals)
        print('  OK borrador cheque propio SIN partner -> id=%s state=%s' % (tp.id, tp.state))
    except Exception as e:
        print('  Borrador cheque propio SIN partner falló (%s); probando CON partner...' % e)
        env.cr.rollback()
        if test_cust:
            pvals['partner_id'] = test_cust.id
            try:
                tp = Pay.create(pvals)
                print('  OK borrador cheque propio CON partner -> id=%s state=%s' % (tp.id, tp.state))
            except Exception as e2:
                print('  ERROR borrador cheque propio CON partner: %s' % e2)
            finally:
                env.cr.rollback()
__EOF_AUDIT__
chmod +x ~/tmp/auditoria_produccion/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/auditoria_produccion:'; ls -R ~/tmp/auditoria_produccion | head -50

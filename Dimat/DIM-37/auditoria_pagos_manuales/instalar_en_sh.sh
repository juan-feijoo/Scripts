#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/auditoria_pagos_manuales
mkdir -p ~/tmp/auditoria_pagos_manuales/scripts && cd ~/tmp/auditoria_pagos_manuales
cat > ~/tmp/auditoria_pagos_manuales/run_all.sh <<'__EOF_AUDIT__'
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
cat > ~/tmp/auditoria_pagos_manuales/scripts/_lib.py <<'__EOF_AUDIT__'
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
cat > ~/tmp/auditoria_pagos_manuales/scripts/01_auditar_pagos_manuales.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Auditoría detallada de los 3 pagos manuales de referencia (RE-X 0001-00000004/5/6)
company = get_company()
h('01 - AUDITORÍA DE LOS 3 PAGOS MANUALES (%s)' % company.name)

Pay = env['account.payment'].with_company(company)

sub('Resumen global de account.payment por diario y estado')
for j in env['account.journal'].with_company(company).search([
    ('company_id', '=', company.id), ('type', 'in', ['bank', 'cash'])
]):
    ps = Pay.search([('company_id', '=', company.id), ('journal_id', '=', j.id)])
    if not ps:
        continue
    by_st = {}
    for p in ps:
        by_st[p.state] = by_st.get(p.state, 0) + 1
    print('  [id=%-3s] %-6s %-35s -> %s (sum=%.2f)' % (
        j.id, j.code, j.name[:35], by_st, sum(ps.mapped('amount'))))

sub('Búsqueda de los 3 pagos manuales')
targets = Pay.search([
    ('company_id', '=', company.id),
    '|', '|',
    ('name', 'in', ['RE-X 0001-00000004', 'RE-X 0001-00000005', 'RE-X 0001-00000006']),
    ('move_id.name', 'in', ['RE-X 0001-00000004', 'RE-X 0001-00000005', 'RE-X 0001-00000006']),
    ('state', '!=', 'draft'),
], order='id')

print('Pagos encontrados: %s -> %s' % (len(targets), targets.mapped('name')))

for p in targets:
    sub('PAGO id=%s | name=%s | move=%s' % (p.id, p.name, p.move_id.name if p.move_id else None))
    dump(p, prefixes=['l10n_'], names=[
        'name', 'state', 'payment_type', 'partner_type', 'partner_id',
        'journal_id', 'payment_method_line_id', 'payment_method_code',
        'destination_account_id', 'outstanding_account_id',
        'amount', 'date', 'memo', 'move_id', 'is_internal_transfer',
        'receiptbook_id', 'force_amount_company_currency',
    ])

    if p.move_id:
        m = p.move_id
        print('\n  [Asiento contable] id=%s name=%s state=%s date=%s journal=%s' % (
            m.id, m.name, m.state, m.date, m.journal_id.code))
        for ml in m.line_ids.sorted('id'):
            print('    ml_id=%-6s acc=%-14s %-38s type=%-18s partner=%-30s deb=%14.2f cre=%14.2f res=%14.2f rec=%s' % (
                ml.id,
                ml.account_id.code,
                (ml.account_id.name or '')[:38],
                ml.account_id.account_type,
                (ml.partner_id.name or '<False>')[:30],
                ml.debit, ml.credit, ml.amount_residual, ml.reconciled,
            ))

    if has_field('account.payment', 'l10n_latam_new_check_ids') and p.l10n_latam_new_check_ids:
        print('\n  [Cheques l10n_latam.check vinculados]')
        for c in p.l10n_latam_new_check_ids:
            dump(c, prefixes=[''], names=None)

    print('\n  [Chatter del pago]')
    chatter(p)
    if p.move_id:
        print('\n  [Chatter del asiento]')
        chatter(p.move_id)
__EOF_AUDIT__
cat > ~/tmp/auditoria_pagos_manuales/scripts/02_verificar_metodos_y_campos_pago.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Métodos de pago, cuentas configuradas y MRO de account.payment (solo lectura)
company = get_company()
h('02 - CONFIGURACIÓN DE CUENTAS Y MRO DE ACCOUNT.PAYMENT (%s)' % company.name)

sub('Cuentas de métodos de pago en CSH2 y BNK3')
for code in ('CSH2', 'BNK3'):
    j = env['account.journal'].with_company(company).search([
        ('company_id', '=', company.id), ('code', '=', code)], limit=1)
    if not j:
        continue
    print('  Diario [%s] %s - %s | default_account=%s (%s)' % (
        j.id, j.code, j.name,
        j.default_account_id.code if j.default_account_id else None,
        j.default_account_id.name if j.default_account_id else None))
    for dir_label, lines in [('inbound', j.inbound_payment_method_line_ids),
                             ('outbound', j.outbound_payment_method_line_ids)]:
        for l in lines:
            print('    %-8s [id=%-3s] %-30s code=%-25s payment_account=%s (%s)' % (
                dir_label, l.id, l.name, l.code,
                l.payment_account_id.code if l.payment_account_id else None,
                l.payment_account_id.name if l.payment_account_id else None))

sub('Cuenta puente 6.0.0.00.030 y cuenta 1.1.1.01.002')
for acode in ('6.0.0.00.030', '1.1.1.01.002', '1.1.1.02.003', '1.1.1.02.004', '1.1.1.02.008', '2.1.1.01.020'):
    a = env['account.account'].with_company(company).search([('code', '=', acode)], limit=1)
    print('  %-14s -> id=%s | %s | type=%s | rec=%s' % (
        acode, a.id if a else None, a.name if a else None,
        a.account_type if a else None, a.reconcile if a else None))

sub('Campos clave de account.payment y MRO (overrides)')
method_sources('account.payment', [
    'action_post',
    'action_draft',
    '_compute_destination_account_id',
    '_compute_outstanding_account_id',
    '_prepare_move_line_default_vals',
    '_synchronize_to_moves',
    '_synchronize_from_moves',
], only_custom=False)
__EOF_AUDIT__
chmod +x ~/tmp/auditoria_pagos_manuales/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/auditoria_pagos_manuales:'; ls -R ~/tmp/auditoria_pagos_manuales | head -50

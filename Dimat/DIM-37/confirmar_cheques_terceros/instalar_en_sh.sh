#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/confirmar_cheques_terceros
mkdir -p ~/tmp/confirmar_cheques_terceros/scripts && cd ~/tmp/confirmar_cheques_terceros
cat > ~/tmp/confirmar_cheques_terceros/run_all.sh <<'__EOF_AUDIT__'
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
cat > ~/tmp/confirmar_cheques_terceros/scripts/_lib.py <<'__EOF_AUDIT__'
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
cat > ~/tmp/confirmar_cheques_terceros/scripts/01_confirmar_cheques_terceros.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Confirmar cheques de terceros importados en CSH2 sin deuda y con cuenta puente 6.0.0.00.030
# NO toca cheques propios (BNK3) ni pagos manuales ajenos a la importación.
# Por defecto DRY_RUN=True (rollback). Para aplicar: DRY_RUN=0
import os

company = get_company()
DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')
THIRD_ACC_CODE = os.environ.get('THIRD_ACC_CODE', '1.1.1.01.002').strip()
BRIDGE_ACC_CODE = os.environ.get('BRIDGE_ACC_CODE', '6.0.0.00.030').strip()

h('01 - CONFIRMAR CHEQUES TERCEROS IMPORTADOS EN CSH2 (%s | DRY_RUN=%s)' % (
    company.name, DRY_RUN))

Account = env['account.account'].with_company(company)
acc_domain_co = [('company_ids', 'in', [company.id])] if has_field('account.account', 'company_ids') else []
third_acc = Account.search([('code', '=', THIRD_ACC_CODE)] + acc_domain_co, limit=1)
bridge_acc = Account.search([('code', '=', BRIDGE_ACC_CODE)] + acc_domain_co, limit=1)
if not third_acc:
    raise RuntimeError('No se encontró cuenta %s' % THIRD_ACC_CODE)
if not bridge_acc:
    raise RuntimeError('No se encontró cuenta puente %s' % BRIDGE_ACC_CODE)

print('Cuenta Débito (cartera): [id=%s] %s - %s (type=%s)' % (
    third_acc.id, third_acc.code, third_acc.name, third_acc.account_type))
print('Cuenta Crédito (puente): [id=%s] %s - %s (type=%s)' % (
    bridge_acc.id, bridge_acc.code, bridge_acc.name, bridge_acc.account_type))

Pay = env['account.payment'].with_company(company)
all_csh2_drafts = Pay.search([
    ('company_id', '=', company.id),
    ('journal_id.code', '=', 'CSH2'),
    ('payment_type', '=', 'inbound'),
    ('state', '=', 'draft'),
], order='id')

targets = all_csh2_drafts.filtered(lambda p: (p.memo or '').startswith('Cheque Tercero NroInt '))
others = all_csh2_drafts - targets

print('Borradores totales en CSH2: %s | De nuestra importación (a procesar): %s | Otros (se omiten): %s' % (
    len(all_csh2_drafts), len(targets), len(others)))
for o in others:
    print('  Omitido [id=%s] partner=%s amount=%.2f memo=%r' % (
        o.id, o.partner_id.name, o.amount, o.memo))

sub('Procesando %s pagos de cheques de terceros' % len(targets))
processed = 0
sum_total = 0.0

for pay in targets:
    # 1. Eliminar cualquier deuda pre-cargada en to_pay_move_line_ids
    if has_field('account.payment', 'to_pay_move_line_ids') and pay.to_pay_move_line_ids:
        pay.write({'to_pay_move_line_ids': [(5, 0, 0)]})

    # 2. Actualizar outstanding_account_id al configurado en el método (1.1.1.01.002)
    pay._compute_outstanding_account_id()

    # 3. Postear pago (asigna RE-X y genera move_id)
    pay.action_post()
    if not pay.move_id:
        raise RuntimeError('Pago id=%s (%s) quedó sin move_id tras action_post' % (pay.id, pay.name))

    # 4. Pasar a borrador para reasignar la línea contrapartida a 6.0.0.00.030 (y asegurar 1.1.1.01.002)
    pay.action_draft()
    m = pay.move_id

    liq_lines = m.line_ids.filtered(lambda l: l.debit > 0)
    ctr_lines = m.line_ids.filtered(lambda l: l.credit > 0)
    if len(liq_lines) != 1 or len(ctr_lines) != 1:
        raise RuntimeError('Asiento %s (pay id=%s) tiene líneas inesperadas: %s' % (
            m.name, pay.id, [(l.account_id.code, l.debit, l.credit) for l in m.line_ids]))

    cmds = []
    if liq_lines[0].account_id.id != third_acc.id:
        cmds.append((1, liq_lines[0].id, {'account_id': third_acc.id}))
    if ctr_lines[0].account_id.id != bridge_acc.id:
        cmds.append((1, ctr_lines[0].id, {'account_id': bridge_acc.id}))
    if cmds:
        m.with_context(skip_invoice_sync=True).write({'line_ids': cmds})

    # 5. Volver a confirmar el pago y verificar resultado idéntico a RE-X 0001-00000004/5/6
    if has_field('account.payment', 'to_pay_move_line_ids') and pay.to_pay_move_line_ids:
        pay.write({'to_pay_move_line_ids': [(5, 0, 0)]})
    pay.action_post()

    # Verificaciones estrictas por cada pago
    m = pay.move_id
    if pay.state != 'paid' or m.state != 'posted':
        raise RuntimeError('Estado inválido en %s (id=%s): pay=%s move=%s' % (
            pay.name, pay.id, pay.state, m.state))
    liq_lines = m.line_ids.filtered(lambda l: l.debit > 0)
    ctr_lines = m.line_ids.filtered(lambda l: l.credit > 0)
    if liq_lines[0].account_id.id != third_acc.id or ctr_lines[0].account_id.id != bridge_acc.id:
        raise RuntimeError('Cuentas incorrectas tras post en %s: %s' % (
            pay.name, [(l.account_id.code, l.debit, l.credit) for l in m.line_ids]))
    if has_field('account.payment', 'to_pay_move_line_ids') and pay.to_pay_move_line_ids:
        raise RuntimeError('Quedó deuda vinculada en %s: %s' % (pay.name, pay.to_pay_move_line_ids.ids))
    for chk in pay.l10n_latam_new_check_ids:
        if chk.payment_state != 'paid' or chk.current_journal_id.id != pay.journal_id.id:
            raise RuntimeError('Estado cheque inválido en %s (chk=%s): state=%s j=%s' % (
                pay.name, chk.name, chk.payment_state, chk.current_journal_id.code))

    processed += 1
    sum_total = round(sum_total + pay.amount, 2)
    if processed <= 5 or processed == len(targets):
        print('  OK [%2d/%2d] %s | %s | %.2f | deb=%s cre=%s' % (
            processed, len(targets), pay.name, pay.partner_id.name[:30], pay.amount,
            liq_lines[0].account_id.code, ctr_lines[0].account_id.code))

print('\nTotal procesados: %s | Suma total: %.2f' % (processed, sum_total))

sub('Control de persistencia (DRY_RUN=%s)' % DRY_RUN)
if DRY_RUN:
    env.cr.rollback()
    print('  [DRY_RUN=True] Se ejecutó env.cr.rollback(). Ningún dato fue modificado.')
    print('  Para aplicar definitivamente, ejecutá con: DRY_RUN=0')
else:
    env.cr.commit()
    print('  [DRY_RUN=False] Se ejecutó env.cr.commit(). Pagos confirmados en la base.')
__EOF_AUDIT__
cat > ~/tmp/confirmar_cheques_terceros/scripts/02_verificar_confirmacion.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Verificación de CSH2, cuenta puente y BNK3 sin tocar (solo lectura)
company = get_company()
h('02 - VERIFICACIÓN POST-CONFIRMACIÓN CHEQUES TERCEROS (%s)' % company.name)

Pay = env['account.payment'].with_company(company)

sub('Pagos de terceros importados (CSH2, memo "Cheque Tercero NroInt ...")')
imp_pays = Pay.search([
    ('company_id', '=', company.id),
    ('journal_id.code', '=', 'CSH2'),
    ('payment_type', '=', 'inbound'),
    ('memo', '=like', 'Cheque Tercero NroInt %'),
])
by_st = {}
sum_by_st = {}
wrong_acc = []
for p in imp_pays:
    by_st[p.state] = by_st.get(p.state, 0) + 1
    sum_by_st[p.state] = round(sum_by_st.get(p.state, 0.0) + p.amount, 2)
    if p.state == 'paid' and p.move_id:
        accs = sorted((l.account_id.code, round(l.debit, 2), round(l.credit, 2)) for l in p.move_id.line_ids)
        codes = {l.account_id.code for l in p.move_id.line_ids}
        if codes != {'1.1.1.01.002', '6.0.0.00.030'}:
            wrong_acc.append((p.name, accs))
print('  Total importados: %s | Estados: %s | Sumas: %s' % (len(imp_pays), by_st, sum_by_st))
print('  Con cuentas distintas a {1.1.1.01.002, 6.0.0.00.030}: %s %s' % (len(wrong_acc), wrong_acc[:5]))

sub('Cheques propios BNK3 (deben seguir en borrador sin tocar)')
bnk3 = Pay.search([
    ('company_id', '=', company.id),
    ('journal_id.code', '=', 'BNK3'),
    ('payment_type', '=', 'outbound'),
])
st_bnk3 = {}
for p in bnk3:
    st_bnk3[p.state] = st_bnk3.get(p.state, 0) + 1
print('  Total BNK3: %s | Estados: %s | Suma=%.2f' % (len(bnk3), st_bnk3, sum(bnk3.mapped('amount'))))

sub('Saldo de cuenta puente 6.0.0.00.030')
bridge = env['account.account'].with_company(company).search([('code', '=', '6.0.0.00.030')], limit=1)
if bridge:
    amls = env['account.move.line'].with_company(company).search([
        ('company_id', '=', company.id),
        ('account_id', '=', bridge.id),
        ('parent_state', '=', 'posted'),
    ])
    print('  Cuenta [id=%s] %s | apuntes posted=%s | saldo=%.2f' % (
        bridge.id, bridge.name, len(amls), sum(amls.mapped('balance'))))
__EOF_AUDIT__
chmod +x ~/tmp/confirmar_cheques_terceros/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/confirmar_cheques_terceros:'; ls -R ~/tmp/confirmar_cheques_terceros | head -50

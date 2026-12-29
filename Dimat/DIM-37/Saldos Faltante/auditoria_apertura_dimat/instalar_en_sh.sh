#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/auditoria_apertura_dimat
mkdir -p ~/tmp/auditoria_apertura_dimat/scripts && cd ~/tmp/auditoria_apertura_dimat
cat > ~/tmp/auditoria_apertura_dimat/run_all.sh <<'__EOF_AUDIT__'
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
cat > ~/tmp/auditoria_apertura_dimat/scripts/_lib.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Helpers comunes. Se ejecuta dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
# MODO SOLO LECTURA: ningún script hace commit.
import base64
import html
import inspect
import os
import re
import traceback

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', 'DIMAT')
OPENING_MOVE_NAMES = ('MISC/26-27/12/0001', 'MISC/26-27/12/0002')


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def clean_tsv(val):
    if val is False or val is None:
        return ''
    return re.sub(r'[\t\r\n]+', ' ', str(val)).strip()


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
    full = full or []
    for fname in sorted(rec._fields):
        if (names and fname in names) or (prefixes and fname.startswith(tuple(prefixes))):
            print('  %-45s %s' % (fname, fmt(rec, fname, None if fname in full else max_len)))


def strip_html(s):
    return html.unescape(re.sub(r'<[^>]+>', ' ', s or '')).strip()


def get_company(name=None):
    name = name or COMPANY_NAME
    all_c = env['res.company'].search([])
    print('Compañías en la base: %s' % [(c.id, c.name, c.vat) for c in all_c])
    companies = env['res.company'].search([('name', 'ilike', name)]) if name else env.company
    if not companies:
        print('!! No se encontró compañía ilike %r, usando primera compañía activa' % name)
        return all_c[:1]
    if len(companies) > 1:
        print('!! Varias compañías coinciden, uso la primera: %s' % companies.mapped('name'))
    return companies[0]


def safe(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None


def has_field(model, fname):
    return fname in env[model]._fields


def chatter(record):
    msgs = env['mail.message'].search([('model', '=', record._name), ('res_id', '=', record.id)], order='date, id')
    for msg in msgs:
        print('  [%s] id=%s tipo=%s autor=%s subtype=%s' % (
            msg.date, msg.id, msg.message_type, msg.author_id.display_name, msg.subtype_id.name))
        body = strip_html(msg.body)
        if body:
            print('      cuerpo: %s' % body[:2000])
        for t in msg.tracking_value_ids:
            fname = t.field_id.name if 'field_id' in t._fields else '?'
            old = t.old_value_char or t.old_value_integer or t.old_value_float or t.old_value_datetime
            new = t.new_value_char or t.new_value_integer or t.new_value_float or t.new_value_datetime
            print('      tracking: %s: %r -> %r' % (fname, old, new))
__EOF_AUDIT__
cat > ~/tmp/auditoria_apertura_dimat/scripts/01_asientos_apertura.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Relevamiento de asientos contables (especialmente APERTURA-CLIENTES y APERTURA-PROVEEDORES)
company = get_company()
h('01 - ASIENTOS CONTABLES Y DE APERTURA (%s)' % company.display_name)

entries = env['account.move'].with_company(company).search([
    ('company_id', '=', company.id),
    ('move_type', '=', 'entry'),
], order='date, id')

sub('Resumen de todos los asientos (move_type=entry): %s registros' % len(entries))
for e in entries:
    print('  id=%s | name=%s | ref=%s | date=%s | state=%s | journal=%s (id=%s) | lines=%s | total=%s' % (
        e.id, e.name, e.ref, e.date, e.state, e.journal_id.name, e.journal_id.id, len(e.line_ids), e.amount_total))

# Detectar campos custom / localización relacionados con reportes TXT
txt_fields = [f for f in env['account.move']._fields if any(k in f.lower() for k in ('txt', 'ignore', 'ignorar', 'citi', 'iva'))]
sub('Campos en account.move relacionados con TXT / IVA: %s' % txt_fields)

opening_moves = entries.filtered(
    lambda m: m.name in OPENING_MOVE_NAMES or 'APERTURA' in (m.ref or '').upper()
)

for m in opening_moves:
    sub('DETALLE ASIENTO %s (id=%s, ref=%s)' % (m.name, m.id, m.ref))
    dump(
        m,
        prefixes=['l10n_', 'x_'],
        names=['id', 'name', 'ref', 'date', 'state', 'journal_id', 'company_id', 'currency_id',
               'amount_total', 'narration', 'create_date', 'create_uid', 'write_date', 'write_uid'] + txt_fields,
    )
    sub('Chatter de %s' % m.name)
    safe(chatter, m)

    sub('Apuntes contables (TSV) de %s: %s líneas' % (m.name, len(m.line_ids)))
    print('OPEN_LINE_HDR\tmove_id\tmove_name\tline_id\taccount_id\taccount_code\taccount_name\taccount_type\t'
          'partner_id\tpartner_vat\tpartner_name\tlabel\tdate_maturity\tdebit\tcredit\tamount_residual\t'
          'reconciled\tfull_reconcile_id\tmatching_number')
    has_match_num = has_field('account.move.line', 'matching_number')
    for l in m.line_ids.sorted('id'):
        acc = l.account_id
        p = l.partner_id
        fr_id = l.full_reconcile_id.id if l.full_reconcile_id else ''
        mnum = l.matching_number if has_match_num else ''
        print('OPEN_LINE\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.2f\t%.2f\t%.2f\t%s\t%s\t%s' % (
            m.id,
            clean_tsv(m.name),
            l.id,
            acc.id,
            clean_tsv(acc.code),
            clean_tsv(acc.name),
            clean_tsv(acc.account_type if has_field('account.account', 'account_type') else ''),
            p.id or '',
            clean_tsv(p.vat),
            clean_tsv(p.name),
            clean_tsv(l.name),
            clean_tsv(l.date_maturity),
            l.debit,
            l.credit,
            l.amount_residual,
            l.reconciled,
            fr_id,
            clean_tsv(mnum),
        ))

env.cr.rollback()
__EOF_AUDIT__
cat > ~/tmp/auditoria_apertura_dimat/scripts/02_pagos_y_conciliaciones.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Relevamiento de pagos (account.payment) y conciliaciones parciales/totales
company = get_company()
h('02 - PAGOS Y CONCILIACIONES EN ODOO (%s)' % company.display_name)

payments = env['account.payment'].with_company(company).search([
    ('company_id', '=', company.id),
], order='date, id')

sub('Todos los registros en account.payment: %s' % len(payments))
has_memo = has_field('account.payment', 'memo')
has_ref = has_field('account.payment', 'ref')
has_move = has_field('account.payment', 'move_id')

print('PAY_HDR\tpay_id\tname\tstate\tdate\tpayment_type\tpartner_type\tpartner_id\tpartner_vat\tpartner_name\t'
      'amount\tcurrency\tjournal\tmemo_or_ref\tmove_id\tmove_name\tcreate_date\tcreate_uid')
for pay in payments:
    memo_val = pay.memo if has_memo else (pay.ref if has_ref else '')
    mv = pay.move_id if has_move else False
    p = pay.partner_id
    print('PAY_ROW\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.2f\t%s\t%s\t%s\t%s\t%s\t%s\t%s' % (
        pay.id,
        clean_tsv(pay.name),
        clean_tsv(pay.state),
        clean_tsv(pay.date),
        clean_tsv(pay.payment_type),
        clean_tsv(pay.partner_type),
        p.id or '',
        clean_tsv(p.vat),
        clean_tsv(p.name),
        pay.amount,
        clean_tsv(pay.currency_id.name),
        clean_tsv(pay.journal_id.name),
        clean_tsv(memo_val),
        mv.id if mv else '',
        clean_tsv(mv.name if mv else ''),
        clean_tsv(pay.create_date),
        clean_tsv(pay.create_uid.name),
    ))
    dump(pay, prefixes=['l10n_', 'x_'], names=['id', 'name', 'state', 'reconciled_invoice_ids', 'reconciled_bill_ids', 'reconciled_statement_line_ids'])

sub('Conciliaciones parciales (account.partial.reconcile) de la compañía')
partials = env['account.partial.reconcile'].search([
    ('company_id', '=', company.id),
], order='id')
print('Total account.partial.reconcile: %s' % len(partials))
print('PARTIAL_HDR\tpr_id\tamount\tmax_date\tfull_rec_id\t'
      'debit_line_id\tdebit_move_id\tdebit_move_name\tdebit_move_type\tdebit_move_ref\tdebit_partner_id\tdebit_partner_vat\tdebit_partner_name\tdebit_label\tdebit_line_amt\t'
      'credit_line_id\tcredit_move_id\tcredit_move_name\tcredit_move_type\tcredit_move_ref\tcredit_partner_id\tcredit_partner_vat\tcredit_partner_name\tcredit_label\tcredit_line_amt')
for pr in partials:
    dl = pr.debit_move_id
    cl = pr.credit_move_id
    dm = dl.move_id
    cm = cl.move_id
    dp = dl.partner_id
    cp = cl.partner_id
    print('PARTIAL_ROW\t%s\t%.2f\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.2f\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.2f' % (
        pr.id,
        pr.amount,
        clean_tsv(pr.max_date),
        pr.full_reconcile_id.id if pr.full_reconcile_id else '',
        dl.id, dm.id, clean_tsv(dm.name), clean_tsv(dm.move_type), clean_tsv(dm.ref),
        dp.id or '', clean_tsv(dp.vat), clean_tsv(dp.name), clean_tsv(dl.name), dl.debit,
        cl.id, cm.id, clean_tsv(cm.name), clean_tsv(cm.move_type), clean_tsv(cm.ref),
        cp.id or '', clean_tsv(cp.vat), clean_tsv(cp.name), clean_tsv(cl.name), cl.credit,
    ))

env.cr.rollback()
__EOF_AUDIT__
cat > ~/tmp/auditoria_apertura_dimat/scripts/03_facturas_cargadas_odoo.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 03 - Relevamiento de TODAS las facturas/NC/ND de proveedores y clientes cargadas en Odoo (incluyendo borrador)
company = get_company()
h('03 - COMPROBANTES DE COMPRAS Y VENTAS CARGADOS EN ODOO (%s)' % company.display_name)

invoices = env['account.move'].with_company(company).search([
    ('company_id', '=', company.id),
    ('move_type', '!=', 'entry'),
], order='move_type, invoice_date, date, id')

counts = {}
for inv in invoices:
    k = (inv.move_type, inv.state)
    counts[k] = counts.get(k, 0) + 1

sub('Resumen por (move_type, state): %s comprobantes totales' % len(invoices))
for k, cnt in sorted(counts.items()):
    print('  %-20s %-12s -> %s' % (k[0], k[1], cnt))

has_doc_type = has_field('account.move', 'l10n_latam_document_type_id')
has_doc_num = has_field('account.move', 'l10n_latam_document_number')
has_pay_state = has_field('account.move', 'payment_state')

# Adjuntos por factura (clave para borradores subidos por PDF/OCR aún sin completar datos)
att_by_move = {}
if invoices:
    atts = env['ir.attachment'].search([
        ('res_model', '=', 'account.move'),
        ('res_id', 'in', invoices.ids),
    ])
    for a in atts:
        att_by_move.setdefault(a.res_id, []).append(a.name)

sub('Detalle completo de comprobantes (TSV)')
print('INV_HDR\tid\tmove_type\tstate\tpayment_state\tname\tdoc_type\tdoc_number\tref\t'
      'journal_name\tpartner_id\tpartner_vat\tpartner_name\tinvoice_date\tdate\tinvoice_date_due\t'
      'currency\tamount_untaxed\tamount_tax\tamount_total\tamount_residual\t'
      'amount_total_signed\tamount_residual_signed\tcreate_date\tcreate_uid\tattachments')

for inv in invoices:
    p = inv.partner_id
    dt_name = inv.l10n_latam_document_type_id.display_name if (has_doc_type and inv.l10n_latam_document_type_id) else ''
    dn_val = inv.l10n_latam_document_number if has_doc_num else ''
    pstate = inv.payment_state if has_pay_state else ''
    att_str = '; '.join(att_by_move.get(inv.id, []))
    print('INV_ROW\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%s\t%s\t%s' % (
        inv.id,
        clean_tsv(inv.move_type),
        clean_tsv(inv.state),
        clean_tsv(pstate),
        clean_tsv(inv.name),
        clean_tsv(dt_name),
        clean_tsv(dn_val),
        clean_tsv(inv.ref),
        clean_tsv(inv.journal_id.name),
        p.id or '',
        clean_tsv(p.vat),
        clean_tsv(p.name),
        clean_tsv(inv.invoice_date),
        clean_tsv(inv.date),
        clean_tsv(inv.invoice_date_due),
        clean_tsv(inv.currency_id.name),
        inv.amount_untaxed,
        inv.amount_tax,
        inv.amount_total,
        inv.amount_residual,
        inv.amount_total_signed,
        inv.amount_residual_signed,
        clean_tsv(inv.create_date),
        clean_tsv(inv.create_uid.name),
        clean_tsv(att_str),
    ))

env.cr.rollback()
__EOF_AUDIT__
cat > ~/tmp/auditoria_apertura_dimat/scripts/04_contactos_y_cuentas.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 04 - Relevamiento de cuentas contables y padrón de contactos (res.partner) para mapeo exacto por CUIT
company = get_company()
h('04 - PLAN DE CUENTAS Y CONTACTOS EN ODOO (%s)' % company.display_name)

# Plan de cuentas compatible con Odoo 17 (company_id) y Odoo 18+ (company_ids)
if has_field('account.account', 'company_ids'):
    acc_domain = [('company_ids', 'in', [company.id])]
elif has_field('account.account', 'company_id'):
    acc_domain = [('company_id', '=', company.id)]
else:
    acc_domain = []

accounts = env['account.account'].with_company(company).search(acc_domain, order='code')
sub('Cuentas contables de la compañía: %s' % len(accounts))
print('ACC_HDR\tid\tcode\tname\taccount_type\treconcile')
for a in accounts:
    atype = a.account_type if has_field('account.account', 'account_type') else ''
    print('ACC_ROW\t%s\t%s\t%s\t%s\t%s' % (
        a.id,
        clean_tsv(a.code),
        clean_tsv(a.name),
        clean_tsv(atype),
        a.reconcile,
    ))

# Diarios de la compañía
journals = env['account.journal'].with_company(company).search([('company_id', '=', company.id)], order='type, id')
sub('Diarios contables: %s' % len(journals))
for j in journals:
    print('JRN_ROW\t%s\t%s\t%s\t%s' % (j.id, clean_tsv(j.code), clean_tsv(j.type), clean_tsv(j.name)))

# Contactos comerciales (incluyendo inactivos por si acaso)
partners = env['res.partner'].with_context(active_test=False).search([
    '|', ('company_id', '=', False), ('company_id', '=', company.id),
    ('parent_id', '=', False),
], order='id')
sub('Contactos comerciales (parent_id=False): %s' % len(partners))
has_afip_resp = has_field('res.partner', 'l10n_ar_afip_responsibility_type_id')
has_id_type = has_field('res.partner', 'l10n_latam_identification_type_id')
print('PARTNER_HDR\tid\tactive\tvat\tid_type\tafip_resp\tref\tname')
for p in partners:
    idt = p.l10n_latam_identification_type_id.name if (has_id_type and p.l10n_latam_identification_type_id) else ''
    afip = p.l10n_ar_afip_responsibility_type_id.name if (has_afip_resp and p.l10n_ar_afip_responsibility_type_id) else ''
    print('PARTNER_ROW\t%s\t%s\t%s\t%s\t%s\t%s\t%s' % (
        p.id,
        p.active,
        clean_tsv(p.vat),
        clean_tsv(idt),
        clean_tsv(afip),
        clean_tsv(p.ref),
        clean_tsv(p.name),
    ))

# Saldos actuales agrupados por cuenta receivable/payable en estado posted
sub('Saldo contable actual en cuentas receivable / payable (moves posted)')
aml_rec_pay = env['account.move.line'].with_company(company).search([
    ('company_id', '=', company.id),
    ('parent_state', '=', 'posted'),
    ('account_id.account_type', 'in', ('asset_receivable', 'liability_payable')),
])
by_acc = {}
for l in aml_rec_pay:
    k = (l.account_id.id, l.account_id.code, l.account_id.name)
    cur = by_acc.setdefault(k, [0, 0.0, 0.0, 0.0])
    cur[0] += 1
    cur[1] += l.debit
    cur[2] += l.credit
    cur[3] += l.amount_residual
for k, vals in sorted(by_acc.items()):
    print('BAL_ACC\tid=%s\t%s %s\tlines=%s\tdebit=%.2f\tcredit=%.2f\tbalance=%.2f\tresidual=%.2f' % (
        k[0], k[1], k[2], vals[0], vals[1], vals[2], vals[1] - vals[2], vals[3]))

env.cr.rollback()
__EOF_AUDIT__
chmod +x ~/tmp/auditoria_apertura_dimat/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/auditoria_apertura_dimat:'; ls -R ~/tmp/auditoria_apertura_dimat | head -50

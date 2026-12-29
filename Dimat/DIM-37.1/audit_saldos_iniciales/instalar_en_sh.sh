#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/audit_saldos_iniciales
mkdir -p ~/tmp/audit_saldos_iniciales/scripts && cd ~/tmp/audit_saldos_iniciales
cat > ~/tmp/audit_saldos_iniciales/run_all.sh <<'__EOF_AUDIT__'
#!/bin/bash
# Ejecuta todos los scripts scripts/[0-9]*.py con odoo-bin shell y genera un zip con los .txt resultantes.
# Uso:  bash ~/tmp/audit_saldos_iniciales/run_all.sh
#       DB=nombre_base bash ~/tmp/audit_saldos_iniciales/run_all.sh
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

# NN - Scripts Python dentro de odoo-bin shell (SOLO LECTURA)
for f in "$BASE"/scripts/[0-9]*.py; do
  [ -f "$f" ] || continue
  n="$(basename "$f" .py)"
  echo ">> Ejecutando $n ..."
  echo "exec(open('$BASE/scripts/_lib.py').read()); exec(open('$f').read())" \
    | odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/$n.txt" 2>&1
done

# Zip con python (no depende del binario zip)
python3 -c "import shutil,sys; print(shutil.make_archive(sys.argv[1], 'zip', sys.argv[2], sys.argv[3]))" \
  "$BASE/${TASK}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos:"; ls -la "$OUT"
echo "Con errores:"; grep -l "Traceback\|!! ERROR" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${TS}.zip  (descargar desde pestaña Editor)"
__EOF_AUDIT__
cat > ~/tmp/audit_saldos_iniciales/scripts/_lib.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Helpers comunes. SOLO LECTURA dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
import html
import os
import re
import traceback

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', '')   # ilike sobre res.company.name (vacío = todas)
CUTOFF_DATE = os.environ.get('CUTOFF_DATE', '2026-12-17')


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
    full = full or []
    for fname in sorted(rec._fields):
        if (names and fname in names) or (prefixes and fname.startswith(tuple(prefixes))):
            print('  %-45s %s' % (fname, fmt(rec, fname, None if fname in full else max_len)))


def get_companies():
    if COMPANY_NAME:
        companies = env['res.company'].search([('name', 'ilike', COMPANY_NAME)])
        if companies:
            return companies
        print('!! No se encontró compañía ilike %r, devuelvo todas' % COMPANY_NAME)
    return env['res.company'].search([], order='id')


def safe(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None


def has_field(model, fname):
    return fname in env[model]._fields


def acc_code(acc, company):
    try:
        return acc.with_company(company).code or ''
    except Exception:
        return getattr(acc, 'code', '') or ''


def fmt_amt(val):
    return '{:,.2f}'.format(float(val or 0.0))
__EOF_AUDIT__
cat > ~/tmp/audit_saldos_iniciales/scripts/01_entorno_y_diarios.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Compañías, configuración contable, fechas de cierre y diarios
h('01 - ENTORNO, COMPAÑÍAS Y DIARIOS (CUTOFF=%s)' % CUTOFF_DATE)

import odoo
print('Odoo release: %s' % (getattr(odoo.release, 'version', '?')))
print('DB: %s' % env.cr.dbname)

companies = get_companies()
for c in companies:
    sub('Compañía: %s (id=%s)' % (c.name, c.id))
    dump(c, names=[
        'name', 'vat', 'currency_id', 'chart_template',
        'fiscalyear_last_month', 'fiscalyear_last_day',
        'fiscalyear_lock_date', 'hard_lock_date', 'sale_lock_date', 'purchase_lock_date',
        'tax_lock_date', 'account_opening_date', 'account_opening_move_id',
        'transfer_account_id', 'income_currency_exchange_account_id', 'expense_currency_exchange_account_id',
        'l10n_ar_afip_responsibility_type_id',
    ])

    sub('Diarios (%s)' % c.name)
    journals = env['account.journal'].with_company(c).with_context(active_test=False).search(
        [('company_id', '=', c.id)], order='type, code, id'
    )
    print('%-5s %-8s %-12s %-6s %-35s %-15s %s' % (
        'ID', 'CODE', 'TYPE', 'ACT', 'NAME', 'DEF_ACC_CODE', 'DEF_ACC_NAME'
    ))
    for j in journals:
        da = j.default_account_id
        print('%-5s %-8s %-12s %-6s %-35s %-15s %s' % (
            j.id, j.code or '', j.type or '', j.active,
            (j.name or '')[:34],
            acc_code(da, c) if da else '-',
            (da.name or '')[:40] if da else '-'
        ))
__EOF_AUDIT__
cat > ~/tmp/audit_saldos_iniciales/scripts/02_plan_de_cuentas.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Plan de cuentas por compañía
h('02 - PLAN DE CUENTAS')

Account = env['account.account'].with_context(active_test=False)
for c in get_companies():
    sub('Plan de cuentas: %s (id=%s)' % (c.name, c.id))
    domain = [('company_ids', 'in', [c.id])] if has_field('account.account', 'company_ids') else [('company_id', '=', c.id)]
    accs = Account.with_company(c).search(domain)
    rows = []
    for a in accs:
        code = acc_code(a, c)
        active = a.active if has_field('account.account', 'active') else (not a.deprecated if has_field('account.account', 'deprecated') else True)
        rows.append((code, a.id, a.name or '', a.account_type or '', a.reconcile, active))
    rows.sort(key=lambda r: (r[0], r[1]))
    print('Total cuentas: %d' % len(rows))
    print('%-16s %-6s %-22s %-6s %-6s %s' % ('CODE', 'ID', 'TYPE', 'RECON', 'ACT', 'NAME'))
    for code, aid, name, atype, recon, active in rows:
        print('%-16s %-6s %-22s %-6s %-6s %s' % (code, aid, atype, recon, active, name))
__EOF_AUDIT__
cat > ~/tmp/audit_saldos_iniciales/scripts/03_asientos_y_facturas_cargadas.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 03 - Resumen de movimientos contables (account.move) y pagos
h('03 - RESUMEN DE ASIENTOS, FACTURAS Y PAGOS')

for c in get_companies():
    sub('Resumen account.move por tipo/estado/diario: %s (id=%s)' % (c.name, c.id))
    env.cr.execute("""
        SELECT
            m.move_type,
            m.state,
            j.code AS journal_code,
            j.name AS journal_name,
            COUNT(*) AS cnt,
            MIN(m.date) AS min_date,
            MAX(m.date) AS max_date,
            COALESCE(SUM(m.amount_total_signed), 0) AS total_signed
        FROM account_move m
        LEFT JOIN account_journal j ON j.id = m.journal_id
        WHERE m.company_id = %s
        GROUP BY m.move_type, m.state, j.code, j.name
        ORDER BY m.move_type, m.state, j.code
    """, (c.id,))
    print('%-14s %-9s %-8s %-30s %6s %-12s %-12s %18s' % (
        'MOVE_TYPE', 'STATE', 'JCODE', 'JNAME', 'CANT', 'MIN_DATE', 'MAX_DATE', 'TOTAL_SIGNED'
    ))
    for mt, st, jc, jn, cnt, mind, maxd, tot in env.cr.fetchall():
        jname_s = str(jn.get('es_AR') or jn.get('en_US') or list(jn.values())[0]) if isinstance(jn, dict) and jn else str(jn or '')
        print('%-14s %-9s %-8s %-30s %6d %-12s %-12s %18s' % (
            mt or '', st or '', jc or '', jname_s[:29], cnt, str(mind), str(maxd), fmt_amt(tot)
        ))

    sub('Listado de TODOS los asientos manuales/varios (move_type = entry): %s' % c.name)
    entries = env['account.move'].search(
        [('company_id', '=', c.id), ('move_type', '=', 'entry')],
        order='date, id'
    )
    print('Total entries: %d' % len(entries))
    for m in entries[:200]:
        total_d = sum(m.line_ids.mapped('debit'))
        total_c = sum(m.line_ids.mapped('credit'))
        has_pay = bool(getattr(m, 'payment_id', False) or getattr(m, 'origin_payment_id', False))
        tag = ' [PAGO]' if has_pay else ''
        print('id=%-6d fecha=%-10s est=%-7s diario=%-6s nro=%-22s lines=%-4d deb=%16s cred=%16s uid=%-20s ref=%s%s' % (
            m.id, str(m.date), m.state, m.journal_id.code or '',
            (m.name or '')[:22], len(m.line_ids), fmt_amt(total_d), fmt_amt(total_c),
            (m.create_uid.login or m.create_uid.name or '')[:20],
            (m.ref or '')[:60], tag
        ))
    if len(entries) > 200:
        print('... (%d entries más omitidos)' % (len(entries) - 200))

    sub('Resumen account.payment: %s' % c.name)
    if 'account.payment' in env:
        env.cr.execute("""
            SELECT p.payment_type, p.partner_type, p.state, j.code, COUNT(*), MIN(p.date), MAX(p.date), COALESCE(SUM(p.amount), 0)
            FROM account_payment p
            LEFT JOIN account_journal j ON j.id = p.journal_id
            WHERE p.company_id = %s
            GROUP BY p.payment_type, p.partner_type, p.state, j.code
            ORDER BY p.payment_type, p.partner_type, p.state, j.code
        """, (c.id,)) if has_field('account.payment', 'company_id') else None
        if has_field('account.payment', 'company_id'):
            rows = env.cr.fetchall()
            if not rows:
                print('  (sin pagos)')
            for pt, prt, st, jc, cnt, mind, maxd, tot in rows:
                print('  type=%-10s partner=%-10s state=%-10s journal=%-8s cnt=%-5d min=%s max=%s sum=%s' % (
                    pt or '', prt or '', st or '', jc or '', cnt, mind, maxd, fmt_amt(tot)
                ))
__EOF_AUDIT__
cat > ~/tmp/audit_saldos_iniciales/scripts/04_saldos_actuales_por_cuenta.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 04 - Balance de Sumas y Saldos actual en Odoo (corte al 2026-12-17, posterior y borrador)
h('04 - SALDOS ACTUALES POR CUENTA EN ODOO (CUTOFF=%s)' % CUTOFF_DATE)

def dump_tb(company, label, where_sql, params):
    sub('%s — %s' % (label, company.name))
    sql = """
        SELECT
            l.account_id,
            SUM(l.debit) AS debit,
            SUM(l.credit) AS credit,
            SUM(l.balance) AS balance,
            COUNT(*) AS cnt
        FROM account_move_line l
        JOIN account_move m ON m.id = l.move_id
        WHERE m.company_id = %s
          AND %s
        GROUP BY l.account_id
        HAVING ABS(SUM(l.debit)) > 0.0001 OR ABS(SUM(l.credit)) > 0.0001
        ORDER BY l.account_id
    """ % ('%s', where_sql)
    env.cr.execute(sql, tuple([company.id] + list(params)))
    raw = env.cr.fetchall()
    if not raw:
        print('  (sin movimientos)')
        return
    acc_map = {a.id: a for a in env['account.account'].with_context(active_test=False).with_company(company).browse([r[0] for r in raw if r[0]])}
    rows = []
    tot_d = tot_c = tot_b = 0.0
    for aid, deb, cred, bal, cnt in raw:
        a = acc_map.get(aid)
        code = acc_code(a, company) if a else '?'
        name = a.name if a else '?'
        atype = a.account_type if a else '?'
        rows.append((code, aid, name, atype, float(deb or 0), float(cred or 0), float(bal or 0), cnt))
        tot_d += float(deb or 0)
        tot_c += float(cred or 0)
        tot_b += float(bal or 0)
    rows.sort(key=lambda r: (r[0], r[1]))
    print('%-15s %-38s %-20s %6s %18s %18s %18s' % ('CODE', 'NAME', 'TYPE', 'LINES', 'DEBIT', 'CREDIT', 'BALANCE'))
    for code, aid, name, atype, deb, cred, bal, cnt in rows:
        print('%-15s %-38s %-20s %6d %18s %18s %18s' % (
            code, (name or '')[:37], (atype or '')[:19], cnt, fmt_amt(deb), fmt_amt(cred), fmt_amt(bal)
        ))
    print('-' * 138)
    print('%-15s %-38s %-20s %6s %18s %18s %18s' % (
        'TOTAL', '', '', '', fmt_amt(tot_d), fmt_amt(tot_c), fmt_amt(tot_b)
    ))

for c in get_companies():
    dump_tb(c, 'A) POSTED <= %s' % CUTOFF_DATE, "m.state = 'posted' AND m.date <= %s", [CUTOFF_DATE])
    dump_tb(c, 'B) POSTED > %s' % CUTOFF_DATE, "m.state = 'posted' AND m.date > %s", [CUTOFF_DATE])
    dump_tb(c, 'C) DRAFT (todas las fechas)', "m.state = 'draft'", [])
__EOF_AUDIT__
cat > ~/tmp/audit_saldos_iniciales/scripts/05_detalle_4_asientos_y_contrapartida.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 05 - Detalle de los asientos manuales NO ligados a pagos (especialmente los 4 asientos de facturas de proveedores)
#      y verificación de conciliaciones parciales / saldos abiertos por partner
h('05 - DETALLE ASIENTOS NO-PAGO Y CONTRAPARTIDAS / SALDOS ABIERTOS')

for c in get_companies():
    sub('Asientos move_type=entry SIN pago (detalle por cuenta): %s' % c.name)
    domain = [('company_id', '=', c.id), ('move_type', '=', 'entry')]
    entries = env['account.move'].search(domain, order='date, id')
    non_pay = []
    for m in entries:
        is_pay = bool(getattr(m, 'payment_id', False) or getattr(m, 'origin_payment_id', False))
        # también chequear si tiene statement_line_id
        is_st = bool(getattr(m, 'statement_line_id', False))
        if not is_pay and not is_st:
            non_pay.append(m)

    print('Total entries no-pago / no-extracto: %d' % len(non_pay))
    for m in non_pay:
        sub('MOVE id=%d | %s | fecha=%s | state=%s | diario=%s | ref=%s | create_uid=%s | create_date=%s' % (
            m.id, m.name, m.date, m.state, m.journal_id.code, m.ref or '',
            m.create_uid.login or m.create_uid.name, m.create_date
        ))
        print('  Total líneas: %d' % len(m.line_ids))
        # Resumen agrupado por cuenta
        by_acc = {}
        for l in m.line_ids:
            k = (acc_code(l.account_id, c), l.account_id.id, l.account_id.name or '', l.account_id.account_type or '')
            if k not in by_acc:
                by_acc[k] = [0, 0.0, 0.0, 0.0, set()]
            by_acc[k][0] += 1
            by_acc[k][1] += l.debit
            by_acc[k][2] += l.credit
            by_acc[k][3] += l.amount_residual
            if l.partner_id:
                by_acc[k][4].add(l.partner_id.id)
        print('  %-15s %-38s %-20s %5s %5s %18s %18s %18s' % (
            'CODE', 'ACCOUNT', 'TYPE', 'LINES', 'PARTN', 'DEBIT', 'CREDIT', 'RESIDUAL'
        ))
        for (code, aid, aname, atype), (cnt, deb, cred, res, pids) in sorted(by_acc.items()):
            print('  %-15s %-38s %-20s %5d %5d %18s %18s %18s' % (
                code, aname[:37], atype[:19], cnt, len(pids), fmt_amt(deb), fmt_amt(cred), fmt_amt(res)
            ))

        # Si son pocas líneas, mostrar muestra
        sample = m.line_ids.sorted(lambda l: (acc_code(l.account_id, c), l.id))[:15]
        print('  Muestra primeras %d líneas:' % len(sample))
        for l in sample:
            print('    lid=%-7d acc=%-12s partner=%-28s deb=%15s cred=%15s res=%15s rec=%-5s name=%s' % (
                l.id, acc_code(l.account_id, c),
                (l.partner_id.name or '-')[:27],
                fmt_amt(l.debit), fmt_amt(l.credit), fmt_amt(l.amount_residual),
                l.reconciled, (l.name or '')[:45]
            ))
        # Verificar si alguna línea de este asiento ya está conciliada (pagos hechos!)
        reconciled_lines = m.line_ids.filtered(lambda l: l.matched_debit_ids or l.matched_credit_ids)
        if reconciled_lines:
            print('  ** Líneas CON conciliaciones (pagos/cruces aplicados): %d' % len(reconciled_lines))
            for rl in reconciled_lines[:10]:
                print('     lid=%d acc=%s partner=%s bal=%s res=%s' % (
                    rl.id, acc_code(rl.account_id, c), rl.partner_id.name or '-',
                    fmt_amt(rl.balance), fmt_amt(rl.amount_residual)
                ))

    sub('Top 20 cuentas por cobrar/pagar con saldo abierto (posted, todas las fechas): %s' % c.name)
    env.cr.execute("""
        SELECT
            l.account_id,
            m.move_type,
            COUNT(*) AS cnt,
            SUM(l.balance) AS balance,
            SUM(l.amount_residual) AS residual
        FROM account_move_line l
        JOIN account_move m ON m.id = l.move_id
        JOIN account_account a ON a.id = l.account_id
        WHERE m.company_id = %s
          AND m.state = 'posted'
          AND a.account_type IN ('asset_receivable', 'liability_payable')
          AND ABS(l.amount_residual) > 0.001
        GROUP BY l.account_id, m.move_type
        ORDER BY l.account_id, m.move_type
    """, (c.id,))
    rows = env.cr.fetchall()
    if not rows:
        print('  (sin saldos abiertos en CxC/CxP)')
    for aid, mt, cnt, bal, res in rows:
        a = env['account.account'].with_context(active_test=False).with_company(c).browse(aid)
        print('  acc=%-12s %-30s move_type=%-14s cnt=%-6d bal=%18s residual=%18s' % (
            acc_code(a, c), (a.name or '')[:29], mt, cnt, fmt_amt(bal), fmt_amt(res)
        ))
__EOF_AUDIT__
chmod +x ~/tmp/audit_saldos_iniciales/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/audit_saldos_iniciales:'; ls -R ~/tmp/audit_saldos_iniciales | head -50

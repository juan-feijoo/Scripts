#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/auditoria_retenciones
mkdir -p ~/tmp/auditoria_retenciones/scripts && cd ~/tmp/auditoria_retenciones
cat > ~/tmp/auditoria_retenciones/run_all.sh <<'__EOF_AUDIT__'
#!/bin/bash
# Ejecuta todos los scripts scripts/[0-9]*.py con odoo-bin shell y genera un zip con los .txt resultantes.
# Uso:  bash ~/tmp/auditoria_retenciones/run_all.sh
#       DB=nombre_base bash ~/tmp/auditoria_retenciones/run_all.sh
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
cat > ~/tmp/auditoria_retenciones/scripts/_lib.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Helpers comunes. Se ejecuta dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
import html
import inspect
import os
import re
import traceback

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA (opcional)
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', '')   # ilike sobre res.company.name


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
        if not companies:
            print('!! No se encontró compañía ilike %r' % COMPANY_NAME)
        return companies
    return env['res.company'].search([])


def safe(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None


def has_field(model, fname):
    return fname in env[model]._fields


def method_sources(model, methods, only_custom=True):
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
cat > ~/tmp/auditoria_retenciones/scripts/01_entorno_modulos.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Entorno, compañías y módulos de localización/retenciones/padrones instalados
import odoo

h('01 - ENTORNO Y COMPAÑÍAS')
print('Odoo release:', odoo.release.version, odoo.release.version_info)
print('DB:', env.cr.dbname)

companies = get_companies()
for c in companies:
    sub('Compañía: %s (id=%s)' % (c.name, c.id))
    dump(c, prefixes=['l10n_ar_', 'account_withholding'],
         names=['name', 'vat', 'country_id', 'state_id', 'currency_id',
                'account_fiscal_country_id', 'chart_template'])

h('01B - MÓDULOS INSTALADOS (l10n_ar / withholding / padron / adhoc / custom)')
mods = env['ir.module.module'].search([
    ('state', '=', 'installed'),
    '|', '|', '|', '|', '|',
    ('name', 'ilike', 'l10n_ar'),
    ('name', 'ilike', 'withholding'),
    ('name', 'ilike', 'padron'),
    ('name', 'ilike', 'retencion'),
    ('name', 'ilike', 'percepcion'),
    ('name', 'ilike', 'suss'),
], order='name')
for m in mods:
    print('  %-45s | %-15s | %s' % (m.name, m.installed_version or '', m.author or ''))

sub('Otros módulos instalados NO Odoo S.A.')
third_party = env['ir.module.module'].search([
    ('state', '=', 'installed'),
    ('author', 'not ilike', 'Odoo S.A.'),
], order='name')
for m in third_party:
    print('  %-45s | %-15s | %s' % (m.name, m.installed_version or '', m.author or ''))

sub('Módulos NO instalados pero disponibles (padron/jujuy/salta/withholding/l10n_ar)')
avail = env['ir.module.module'].search([
    ('state', '!=', 'installed'),
    '|', '|', '|', '|',
    ('name', 'ilike', 'padron'),
    ('name', 'ilike', 'jujuy'),
    ('name', 'ilike', 'salta'),
    ('name', 'ilike', 'withholding'),
    ('name', 'ilike', 'l10n_ar_ux'),
], order='name')
for m in avail:
    print('  %-45s | %-12s | %s' % (m.name, m.state, m.shortdesc or ''))
__EOF_AUDIT__
cat > ~/tmp/auditoria_retenciones/scripts/02_impuestos_retenciones.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Listado completo de account.tax y account.tax.group (activos + archivados)

h('02 - CAMPOS l10n_ar / withholding EN account.tax')
tax_fields = sorted(f for f in env['account.tax']._fields
                    if any(k in f for k in ('l10n_', 'withholding', 'padron', 'aliquot', 'regimen', 'threshold', 'scale', 'tax_type', 'code', 'state')))
print(', '.join(tax_fields))

h('02B - GRUPOS DE IMPUESTOS (account.tax.group)')
for g in env['account.tax.group'].with_context(active_test=False).search([], order='company_id, id'):
    extra = []
    for f in ('l10n_ar_tribute_afip_code', 'l10n_ar_vat_afip_code', 'country_id', 'tax_payable_account_id', 'tax_receivable_account_id'):
        if has_field('account.tax.group', f) and g[f]:
            extra.append('%s=%s' % (f, fmt(g, f)))
    print('  id=%-4s | comp=%-25s | name=%-35s | %s' % (
        g.id, g.company_id.name if g.company_id else '-', g.name, ' | '.join(extra)))

h('02C - TODOS LOS IMPUESTOS (activos e inactivos) CON DETALLE')
Tax = env['account.tax'].with_context(active_test=False)
all_taxes = Tax.search([], order='company_id, active desc, type_tax_use, id')
print('Total account.tax: %s (activos: %s, archivados: %s)' % (
    len(all_taxes),
    len(all_taxes.filtered('active')),
    len(all_taxes.filtered(lambda t: not t.active)),
))

interesting_fields = [
    'active', 'company_id', 'name', 'description', 'type_tax_use', 'amount_type', 'amount',
    'tax_group_id', 'price_include', 'include_base_amount', 'country_id',
    'l10n_ar_tax_type', 'l10n_ar_state_id', 'l10n_ar_code', 'l10n_ar_withholding_payment_type',
    'l10n_ar_non_taxable_amount', 'l10n_ar_minimum_threshold', 'l10n_ar_scale_id',
    'l10n_ar_withholding_sequence_id', 'l10n_ar_type_tax_use', 'l10n_ar_tribute_afip_code',
    'l10n_ar_vat_afip_code', 'l10n_ar_withholding_aliquot_source',
]
present_fields = [f for f in interesting_fields if has_field('account.tax', f)]
# Agregar cualquier otro campo custom/withholding/padron presente
for f in tax_fields:
    if f not in present_fields and f not in ('company_id', 'name'):
        present_fields.append(f)

for t in all_taxes:
    # Filtrar para mostrar todos si son <= 250, o marcar claramente
    tag = 'ACT' if t.active else 'ARC'
    print('\n[%s] id=%-4s | comp=%-20s | use=%-10s | grp=%-28s | amt=%s (%s) | %s' % (
        tag, t.id, (t.company_id.name or '')[:20], t.type_tax_use or '',
        (t.tax_group_id.name or '')[:28], t.amount, t.amount_type, t.name))
    extras = []
    for f in present_fields:
        if f in ('active', 'company_id', 'name', 'type_tax_use', 'amount_type', 'amount', 'tax_group_id', 'country_id'):
            continue
        val = t[f]
        if val:
            extras.append('%s=%s' % (f, fmt(t, f, max_len=80)))
    if extras:
        print('      ' + ' | '.join(extras))
__EOF_AUDIT__
cat > ~/tmp/auditoria_retenciones/scripts/03_uso_actual_y_riesgo_archivado.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 03 - Auditoría de uso actual de cada impuesto/retención/percepción + DRY-RUN de archivado

h('03 - USO ACTUAL DE IMPUESTOS Y RETENCIONES (SOLO LECTURA)')
Tax = env['account.tax'].with_context(active_test=False)
all_taxes = Tax.search([], order='company_id, active desc, type_tax_use, id')

# Pre-contar referencias por SQL para máxima velocidad y precisión
cr = env.cr

def sql_counts(query):
    cr.execute(query)
    return dict(cr.fetchall())

# account.move.line.tax_line_id
aml_tax_line = sql_counts("""
    SELECT tax_line_id, COUNT(*) FROM account_move_line
    WHERE tax_line_id IS NOT NULL GROUP BY tax_line_id
""")

# account_move_line_account_tax_rel
cr.execute("""
    SELECT EXISTS (SELECT 1 FROM information_schema.tables
                   WHERE table_name = 'account_move_line_account_tax_rel')
""")
aml_rel = {}
if cr.fetchone()[0]:
    aml_rel = sql_counts("""
        SELECT account_tax_id, COUNT(*) FROM account_move_line_account_tax_rel
        GROUP BY account_tax_id
    """)

# product_taxes_rel / product_supplier_taxes_rel
prod_sale = sql_counts("SELECT tax_id, COUNT(*) FROM product_taxes_rel GROUP BY tax_id")
prod_purch = sql_counts("SELECT tax_id, COUNT(*) FROM product_supplier_taxes_rel GROUP BY tax_id")

# sale.order.line / purchase.order.line
sol_rel = {}
cr.execute("SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name = 'account_tax_sale_order_line_rel')")
if cr.fetchone()[0]:
    sol_rel = sql_counts("SELECT account_tax_id, COUNT(*) FROM account_tax_sale_order_line_rel GROUP BY account_tax_id")

pol_rel = {}
cr.execute("SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name = 'account_tax_purchase_order_line_rel')")
if cr.fetchone()[0]:
    pol_rel = sql_counts("SELECT account_tax_id, COUNT(*) FROM account_tax_purchase_order_line_rel GROUP BY account_tax_id")

# account.fiscal.position.tax
fpos_src = sql_counts("SELECT tax_src_id, COUNT(*) FROM account_fiscal_position_tax WHERE tax_src_id IS NOT NULL GROUP BY tax_src_id")
fpos_dst = sql_counts("SELECT tax_dest_id, COUNT(*) FROM account_fiscal_position_tax WHERE tax_dest_id IS NOT NULL GROUP BY tax_dest_id")

# Retenciones en account.payment (l10n_ar_withholding_line / account_payment)
pay_wht = {}
for tbl, col in [
    ('l10n_ar_payment_withholding', 'tax_id'),
    ('l10n_ar_payment_register_withholding', 'tax_id'),
    ('account_payment', 'tax_withholding_id'),
]:
    cr.execute("SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name = %s)", (tbl,))
    if cr.fetchone()[0]:
        cr.execute("""
            SELECT EXISTS (SELECT 1 FROM information_schema.columns
                           WHERE table_name = %s AND column_name = %s)
        """, (tbl, col))
        if cr.fetchone()[0]:
            counts = sql_counts("SELECT %s, COUNT(*) FROM %s WHERE %s IS NOT NULL GROUP BY %s" % (col, tbl, col, col))
            for k, v in counts.items():
                pay_wht[k] = pay_wht.get(k, 0) + v
            print('Tabla de pagos con retención detectada: %s.%s (%s impuestos distintos)' % (tbl, col, len(counts)))

# Detectar tablas relacionales adicionales que apunten a account.tax (ej. res.partner impuestos/padrones)
cr.execute("""
    SELECT c.table_name, c.column_name
    FROM information_schema.columns c
    JOIN information_schema.table_constraints tc
      ON tc.table_name = c.table_name AND tc.constraint_type = 'FOREIGN KEY'
    JOIN information_schema.key_column_usage kcu
      ON kcu.constraint_name = tc.constraint_name AND kcu.column_name = c.column_name
    JOIN information_schema.constraint_column_usage ccu
      ON ccu.constraint_name = tc.constraint_name
    WHERE ccu.table_name = 'account_tax'
      AND c.table_name NOT IN (
        'account_move_line', 'account_move_line_account_tax_rel',
        'product_taxes_rel', 'product_supplier_taxes_rel',
        'account_tax_sale_order_line_rel', 'account_tax_purchase_order_line_rel',
        'account_fiscal_position_tax', 'account_tax_repartition_line',
        'account_tax_filiation_rel', 'l10n_ar_payment_withholding',
        'l10n_ar_payment_register_withholding'
      )
    ORDER BY c.table_name, c.column_name
""")
extra_fks = cr.fetchall()
extra_counts = {}
sub('Otras tablas con FK hacia account_tax')
for tbl, col in extra_fks:
    try:
        cnt = sql_counts("SELECT %s, COUNT(*) FROM %s WHERE %s IS NOT NULL GROUP BY %s" % (col, tbl, col, col))
        if cnt:
            print('  %s.%s -> %s impuestos referenciados (total %s filas)' % (tbl, col, len(cnt), sum(cnt.values())))
            for k, v in cnt.items():
                extra_counts.setdefault(k, []).append('%s.%s:%s' % (tbl, col, v))
    except Exception as e:
        print('  %s.%s -> error: %s' % (tbl, col, e))

sub('Matriz de uso por impuesto (id | est | use | aml_rel | aml_tax | pay_wht | prod_s | prod_p | sol | pol | fpos | otros | nombre)')
for t in all_taxes:
    tid = t.id
    u_aml_r = aml_rel.get(tid, 0)
    u_aml_t = aml_tax_line.get(tid, 0)
    u_pay = pay_wht.get(tid, 0)
    u_ps = prod_sale.get(tid, 0)
    u_pp = prod_purch.get(tid, 0)
    u_sol = sol_rel.get(tid, 0)
    u_pol = pol_rel.get(tid, 0)
    u_fp = fpos_src.get(tid, 0) + fpos_dst.get(tid, 0)
    u_ext = ','.join(extra_counts.get(tid, []))
    total = u_aml_r + u_aml_t + u_pay + u_ps + u_pp + u_sol + u_pol + u_fp
    mark = 'USADO' if (total or u_ext) else 'LIBRE'
    print('  %5s | %3s | %5s | %-9s | r:%4s t:%4s | p:%4s | ps:%3s pp:%3s | so:%3s po:%3s | fp:%2s | %s | %s' % (
        tid, 'ACT' if t.active else 'ARC', mark, (t.type_tax_use or '')[:9],
        u_aml_r, u_aml_t, u_pay, u_ps, u_pp, u_sol, u_pol, u_fp,
        u_ext or '-', t.name))

h('03B - IMPUESTOS CONFIGURADOS COMO DEFAULT EN res.company / ir.default')
for c in get_companies():
    for fname in ('account_sale_tax_id', 'account_purchase_tax_id'):
        if has_field('res.company', fname):
            print('  company=%s | %s = %s' % (c.name, fname, fmt(c, fname)))

defs = env['ir.default'].search([('field_id.relation', '=', 'account.tax')])
for d in defs:
    print('  ir.default model=%s field=%s json=%s' % (d.field_id.model, d.field_id.name, d.json_value))

h('03C - DRY-RUN DE ARCHIVADO (active=False) + ROLLBACK')
# Probar archivar los impuestos de retención/percepción LIBRES en una transacción que SIEMPRE hace rollback
print('IMPORTANTE: esta prueba corre con savepoint y rollback. NO modifica la base.')
try:
    with cr.savepoint():
        # Solo probar activos con uso = 0 (en movimientos/pagos/productos/ordenes/fpos)
        candidates = all_taxes.filtered(lambda t: t.active and not (
            aml_rel.get(t.id, 0) or aml_tax_line.get(t.id, 0) or pay_wht.get(t.id, 0)
            or prod_sale.get(t.id, 0) or prod_purch.get(t.id, 0)
            or sol_rel.get(t.id, 0) or pol_rel.get(t.id, 0)
            or fpos_src.get(t.id, 0) or fpos_dst.get(t.id, 0)
            or extra_counts.get(t.id)
        ))
        print('Candidatos activos sin uso detectado: %s' % len(candidates))
        ok = 0
        fail = []
        for t in candidates:
            try:
                with cr.savepoint():
                    t.write({'active': False})
                    ok += 1
            except Exception as e:
                fail.append((t.id, t.name, str(e)))
        print('OK al archivar en dry-run: %s | Fallaron: %s' % (ok, len(fail)))
        for tid, tname, err in fail:
            print('  FAIL id=%s (%s): %s' % (tid, tname, err))
        raise RuntimeError('ROLLBACK_DRY_RUN')
except RuntimeError as e:
    if str(e) != 'ROLLBACK_DRY_RUN':
        raise
    print('Rollback ejecutado correctamente. Base intacta.')
__EOF_AUDIT__
cat > ~/tmp/auditoria_retenciones/scripts/04_padrones_y_sistemas.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 04 - Padrones, escalas, crons, automatizaciones y código custom sobre retenciones/percepciones

h('04 - MODELOS RELACIONADOS CON PADRONES / RETENCIONES / ESCALAS / JUJUY / SALTA')
models = env['ir.model'].search([
    '|', '|', '|', '|', '|', '|',
    ('model', 'ilike', 'padron'),
    ('model', 'ilike', 'withholding'),
    ('model', 'ilike', 'aliquot'),
    ('model', 'ilike', 'scale'),
    ('model', 'ilike', 'jujuy'),
    ('model', 'ilike', 'salta'),
    ('model', 'ilike', 'suss'),
], order='model')
for m in models:
    cnt = '?'
    try:
        cnt = env[m.model].with_context(active_test=False).search_count([])
    except Exception:
        pass
    print('  %-50s | regs=%-8s | %s' % (m.model, cnt, m.name or ''))

h('04B - ESCALAS / TABLAS DE GANANCIAS (si existen)')
for mname in ('l10n_ar.earnings.scale.line', 'l10n_ar.tax.scale', 'account.tax.scale', 'l10n_ar.withholding.scale'):
    if mname in env:
        recs = env[mname].search([], limit=50)
        sub('%s (%s registros)' % (mname, env[mname].search_count([])))
        for r in recs:
            print('  id=%s | %s' % (r.id, r.display_name))

h('04C - CRONS RELACIONADOS (activos e inactivos)')
crons = env['ir.cron'].with_context(active_test=False).search([
    '|', '|', '|', '|',
    ('name', 'ilike', 'padron'),
    ('name', 'ilike', 'retenc'),
    ('name', 'ilike', 'percep'),
    ('name', 'ilike', 'withhold'),
    ('name', 'ilike', 'l10n_ar'),
], order='active desc, name')
for crn in crons:
    print('  [%s] id=%-4s | model=%-30s | %s' % (
        'ACT' if crn.active else 'ARC', crn.id, crn.model_id.model or '-', crn.name))

h('04D - AUTOMATIZACIONES Y ACCIONES DE SERVIDOR SOBRE account.tax / account.payment / res.partner')
autos = env['base.automation'].with_context(active_test=False).search([
    ('model_id.model', 'in', ['account.tax', 'account.payment', 'account.move', 'res.partner']),
])
for a in autos:
    print('  [%s] model=%-18s | trigger=%-20s | %s' % ('ACT' if a.active else 'ARC', a.model_id.model, a.trigger, a.name))

h('04E - OVERRIDES DE CÓDIGO CUSTOM SOBRE RETENCIONES')
safe(method_sources, 'account.tax', ['write', 'unlink', 'compute_all', '_l10n_ar_get_withholding_amount'], only_custom=True)
safe(method_sources, 'account.payment', ['action_post', '_compute_l10n_ar_withholding_ids', '_prepare_withholding_move_line_default_values'], only_custom=True)
__EOF_AUDIT__
chmod +x ~/tmp/auditoria_retenciones/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/auditoria_retenciones:'; ls -R ~/tmp/auditoria_retenciones | head -50

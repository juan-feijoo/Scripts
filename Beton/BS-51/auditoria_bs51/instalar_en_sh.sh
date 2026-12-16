#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/auditoria_bs51
mkdir -p ~/tmp/auditoria_bs51/scripts && cd ~/tmp/auditoria_bs51
cat > ~/tmp/auditoria_bs51/run_all.sh <<'__EOF_AUDIT__'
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
cat > ~/tmp/auditoria_bs51/scripts/_lib.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Helpers comunes. Se ejecuta dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
import html
import inspect
import os
import re
import traceback
import unicodedata

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', 'bet')   # búsqueda sin acentos sobre res.company.name


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def norm_str(val):
    s = unicodedata.normalize('NFKD', val or '')
    return ''.join(c for c in s if not unicodedata.combining(c)).lower().strip()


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
        items = ', '.join('%s(id=%s)' % (r.display_name, r.id) for r in val[:25])
        return '%s registros: %s%s' % (len(val), items, ' ...' if len(val) > 25 else '')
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
    target = norm_str(name or COMPANY_NAME)
    all_companies = env['res.company'].with_context(active_test=False).search([], order='id')
    if not target:
        return env.company
    matches = all_companies.filtered(lambda c: target in norm_str(c.name))
    if not matches:
        print('!! No se encontró compañía con %r. Disponibles: %s' % (
            target, [(c.id, c.name) for c in all_companies]))
        return env.company
    if len(matches) > 1:
        print('!! Varias compañías coinciden con %r, uso la primera: %s' % (
            target, [(c.id, c.name) for c in matches]))
    return matches[0]


def company_domain(model, company, include_shared=False):
    fields = env[model]._fields
    if 'company_id' in fields:
        return [('company_id', 'in', [company.id, False])] if include_shared else [('company_id', '=', company.id)]
    if 'company_ids' in fields:
        return [('company_ids', 'in', [company.id])]
    return []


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


def method_sources(model, methods, only_custom=True):
    """Para cada método, lista qué módulos lo definen (MRO) e imprime la fuente de los no core."""
    if model not in env:
        print('  (modelo %s no instalado)' % model)
        return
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
cat > ~/tmp/auditoria_bs51/scripts/01_empresas_y_modulos.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Compañías, configuración de Betón, módulos instalados y parámetros clave

h('01 - TODAS LAS COMPAÑÍAS (res.company)')
companies = env['res.company'].with_context(active_test=False).search([], order='id')
for c in companies:
    c_env = c.with_company(c)
    resp = fmt(c_env, 'l10n_ar_afip_responsibility_type_id') if has_field('res.company', 'l10n_ar_afip_responsibility_type_id') else 'N/A'
    chart = fmt(c_env, 'chart_template') if has_field('res.company', 'chart_template') else 'N/A'
    print('  [id=%s] %-30s active=%-5s currency=%-8s country=%-12s vat=%-15s chart=%-15s resp_iva=%s' % (
        c.id, c.name, c.active, c.currency_id.name, c.country_id.code, c.vat or False, chart, resp
    ))

company = get_company()
h('01B - DUMP COMPLETO DE COMPAÑÍA OBJETIVO: %s (id=%s)' % (company.name, company.id))
c_ctx = company.with_company(company)
dump(c_ctx, prefixes=[''])

if company.partner_id:
    sub('Partner de la compañía: %s (id=%s)' % (company.partner_id.display_name, company.partner_id.id))
    dump(company.partner_id, prefixes=['l10n_', 'property_account_'], names=[
        'name', 'vat', 'street', 'city', 'zip', 'state_id', 'country_id', 'email', 'phone', 'company_id',
    ])

h('01C - MÓDULOS INSTALADOS NO-ODOO O CUSTOM (/src/user/ o author != Odoo S.A.)')
mods = env['ir.module.module'].search([('state', '=', 'installed')], order='name')
custom_mods = mods.filtered(lambda m: 'Odoo S.A.' not in (m.author or ''))
print('Total instalados: %s | No-Odoo: %s' % (len(mods), len(custom_mods)))
for m in custom_mods:
    print('  %-40s v=%-18s author=%s' % (m.name, m.latest_version, m.author))

sub('Módulos core/l10n relevantes instalados')
prefixes_core = ('account', 'l10n_ar', 'l10n_latam', 'sale', 'purchase', 'stock', 'point_of_sale', 'mrp', 'crm', 'base_automation', 'web_studio')
for m in mods.filtered(lambda m: m.name.startswith(prefixes_core)):
    print('  %-40s v=%-18s' % (m.name, m.latest_version))

h('01D - PARÁMETROS DEL SISTEMA RELEVANTES (ir.config_parameter)')
params = env['ir.config_parameter'].search([], order='key')
skip_kw = ('secret', 'token', 'password', 'uuid', 'private', 'key', 'pass', 'salt')
keep_pref = ('account.', 'sale.', 'purchase.', 'stock.', 'point_of_sale.', 'l10n_ar.', 'base_setup.', 'product.')
for p in params:
    k_low = (p.key or '').lower()
    if any(sk in k_low for sk in skip_kw):
        continue
    if p.key.startswith(keep_pref):
        print('  %-55s = %s' % (p.key, (p.value or '')[:150]))
__EOF_AUDIT__
cat > ~/tmp/auditoria_bs51/scripts/02_diarios_y_pagos.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Diarios contables, métodos de pago, movimientos y referencias cruzadas

company = get_company()
h('02 - TODOS LOS DIARIOS DE %s (id=%s) (incluyendo archivados)' % (company.name, company.id))
journals = env['account.journal'].with_context(active_test=False).search(
    company_domain('account.journal', company), order='type, sequence, id'
)
print('Total diarios encontrados: %s' % len(journals))

for j in journals:
    j_ctx = j.with_company(company)
    use_docs = fmt(j_ctx, 'l10n_latam_use_documents') if has_field('account.journal', 'l10n_latam_use_documents') else 'N/A'
    pos_num = fmt(j_ctx, 'l10n_ar_afip_pos_number') if has_field('account.journal', 'l10n_ar_afip_pos_number') else 'N/A'
    pos_sys = fmt(j_ctx, 'l10n_ar_afip_pos_system') if has_field('account.journal', 'l10n_ar_afip_pos_system') else 'N/A'
    sub('Journal [id=%s] %s | code=%s | type=%s | active=%s' % (j.id, j.name, j.code, j.type, j.active))
    print('  use_docs=%s | afip_pos_number=%s | afip_pos_system=%s' % (use_docs, pos_num, pos_sys))
    dump(j_ctx, prefixes=['l10n_', 'default_', 'suspense_', 'profit_', 'loss_', 'refund_', 'payment_', 'restrict_', 'check_'],
         names=['currency_id', 'company_id', 'bank_account_id', 'sequence_override_regex', 'invoice_reference_type', 'invoice_reference_model'])

    # Conteo de asientos por estado
    moves = env['account.move'].with_context(active_test=False).search([('journal_id', '=', j.id)])
    by_state = {}
    for m in moves:
        k = '%s/%s' % (m.move_type, m.state)
        by_state[k] = by_state.get(k, 0) + 1
    print('  account.move total=%s | detalle=%s' % (len(moves), by_state))

    if 'account.payment' in env:
        pay_cnt = env['account.payment'].with_context(active_test=False).search_count([('journal_id', '=', j.id)])
        print('  account.payment total=%s' % pay_cnt)

    # Líneas de métodos de pago (inbound / outbound)
    for field_name in ('inbound_payment_method_line_ids', 'outbound_payment_method_line_ids'):
        if has_field('account.journal', field_name):
            lines = j_ctx[field_name]
            if lines:
                print('  %s (%s):' % (field_name, len(lines)))
                for ln in lines:
                    p_acc = fmt(ln, 'payment_account_id') if has_field('account.payment.method.line', 'payment_account_id') else 'N/A'
                    pm = fmt(ln, 'payment_method_id') if has_field('account.payment.method.line', 'payment_method_id') else 'N/A'
                    print('    - [id=%s] name=%r | method=%s | account=%s' % (ln.id, ln.name, pm, p_acc))

h('02B - DIARIOS DE OTRAS COMPAÑÍAS / SIN COMPAÑÍA (referencia rápida)')
other_j = env['account.journal'].with_context(active_test=False).search([('company_id', '!=', company.id)], order='company_id, id')
for j in other_j:
    print('  [id=%s] comp=%s | %s (%s) type=%s active=%s' % (
        j.id, j.company_id.name, j.name, j.code, j.type, j.active
    ))

h('02C - REFERENCIAS A DIARIOS DE %s EN OTROS MODELOS' % company.name)
j_ids = set(journals.ids)

if 'crm.team' in env:
    sub('crm.team')
    teams = env['crm.team'].with_context(active_test=False).search([])
    for t in teams:
        dump(t, names=['name', 'company_id', 'active', 'journal_id', 'invoiced_target'])

if 'pos.config' in env:
    sub('pos.config & pos.payment.method')
    for pc in env['pos.config'].with_context(active_test=False).search(company_domain('pos.config', company)):
        dump(pc, names=['name', 'company_id', 'active', 'journal_id', 'invoice_journal_id', 'payment_method_ids'])
    for pm in env['pos.payment.method'].with_context(active_test=False).search(company_domain('pos.payment.method', company)):
        dump(pm, names=['name', 'company_id', 'active', 'journal_id', 'outstanding_account_id', 'receivable_account_id', 'is_cash_count'])

sub('ir.default apuntando a diarios o compañías')
defs = env['ir.default'].search([('company_id', 'in', [company.id, False])], order='id')
for d in defs:
    print('  [id=%s] comp=%s field=%s.%s user=%s json=%s' % (
        d.id, d.company_id.name if d.company_id else False,
        d.field_id.model, d.field_id.name, d.user_id.login if d.user_id else False, d.json_value
    ))
__EOF_AUDIT__
cat > ~/tmp/auditoria_bs51/scripts/03_plan_cuentas_impuestos.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 03 - Plan de cuentas, impuestos, posiciones fiscales, plazos de pago, secuencias y documentos

company = get_company()
h('03 - PLAN DE CUENTAS DE %s (id=%s)' % (company.name, company.id))
acc_dom = company_domain('account.account', company)
accounts = env['account.account'].with_context(active_test=False).with_company(company).search(acc_dom, order='code, id')
print('Total cuentas en %s: %s' % (company.name, len(accounts)))

by_type = {}
for a in accounts:
    by_type[a.account_type] = by_type.get(a.account_type, 0) + 1
print('Resumen por account_type: %s' % by_type)

sub('Listado de cuentas')
for a in accounts:
    rec_flag = 'R' if a.reconcile else '-'
    act_flag = a.active if has_field('account.account', 'active') else (not a.deprecated if has_field('account.account', 'deprecated') else True)
    c_info = ('comps=%s' % a.company_ids.ids) if has_field('account.account', 'company_ids') else ('comp=%s' % a.company_id.id)
    print('  [id=%-4s] %-14s %-55s %-22s %s act=%-5s %s' % (
        a.id, a.code, (a.name or '')[:55], a.account_type, rec_flag, act_flag, c_info
    ))

h('03B - IMPUESTOS (account.tax) DE %s' % company.name)
taxes = env['account.tax'].with_context(active_test=False).with_company(company).search(
    company_domain('account.tax', company), order='type_tax_use, sequence, id'
)
print('Total impuestos: %s' % len(taxes))
for t in taxes:
    afip_vat = fmt(t, 'l10n_ar_vat_afip_code') if has_field('account.tax', 'l10n_ar_vat_afip_code') else ''
    t_grp = t.tax_group_id.name if t.tax_group_id else False
    print('  [id=%-4s] %-38s use=%-8s type=%-8s amt=%-8s act=%-5s grp=%-18s vat_afip=%s' % (
        t.id, (t.name or '')[:38], t.type_tax_use, t.amount_type, t.amount, t.active, t_grp, afip_vat
    ))

h('03C - POSICIONES FISCALES (account.fiscal.position)')
fps = env['account.fiscal.position'].with_context(active_test=False).search(
    company_domain('account.fiscal.position', company), order='sequence, id'
)
print('Total posiciones fiscales: %s' % len(fps))
for fp in fps:
    dump(fp, prefixes=['l10n_'], names=['name', 'active', 'auto_apply', 'company_id', 'tax_ids', 'account_ids'])

h('03D - TÉRMINOS DE PAGO (account.payment.term)')
pts = env['account.payment.term'].with_context(active_test=False).search(
    company_domain('account.payment.term', company, include_shared=True), order='company_id, sequence, id'
)
for pt in pts:
    print('  [id=%-4s] comp=%-15s active=%-5s name=%s' % (
        pt.id, pt.company_id.name if pt.company_id else 'GLOBAL', pt.active, pt.name
    ))

h('03E - TIPOS DE DOCUMENTO (l10n_latam.document.type) RELEVANTES')
if 'l10n_latam.document.type' in env:
    dts = env['l10n_latam.document.type'].with_context(active_test=False).search([
        '|', ('country_id.code', '=', 'AR'), ('country_id', '=', False)
    ], order='code, id')
    print('Total document types AR/global: %s (activos=%s)' % (len(dts), len(dts.filtered('active'))))
    for dt in dts.filtered('active'):
        prefix = getattr(dt, 'doc_code_prefix', False)
        internal = getattr(dt, 'internal_type', False)
        print('  [id=%-4s] code=%-5s prefix=%-10s internal=%-15s name=%s' % (
            dt.id, dt.code, prefix, internal, dt.name
        ))

h('03F - SECUENCIAS DE %s (ir.sequence)' % company.name)
seqs = env['ir.sequence'].with_context(active_test=False).search([('company_id', '=', company.id)], order='code, id')
print('Total secuencias de %s: %s' % (company.name, len(seqs)))
for s in seqs:
    print('  [id=%-4s] code=%-30s prefix=%-15s next=%-6s pad=%-2s active=%-5s name=%s' % (
        s.id, s.code or '-', s.prefix or '', s.number_next, s.padding, s.active, s.name
    ))
__EOF_AUDIT__
cat > ~/tmp/auditoria_bs51/scripts/04_ventas_listas_stock_pos.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 04 - Listas de precios, equipos de venta, inventario, PdV y volúmenes multi-compañía

company = get_company()
h('04 - LISTAS DE PRECIOS (product.pricelist)')
if 'product.pricelist' in env:
    pls = env['product.pricelist'].with_context(active_test=False).search([], order='company_id, sequence, id')
    print('Total listas de precios: %s' % len(pls))
    for pl in pls:
        items = pl.item_ids
        comp_name = pl.company_id.name if pl.company_id else 'GLOBAL (company_id=False)'
        sub('[id=%s] %s | comp=%s | currency=%s | active=%s | items=%s' % (
            pl.id, pl.name, comp_name, pl.currency_id.name, pl.active, len(items)
        ))
        dump(pl, prefixes=[''], names=['name', 'company_id', 'currency_id', 'active', 'discount_policy', 'country_group_ids'])
        for it in items[:20]:
            print('    item[id=%s] applied_on=%s compute_price=%s fixed=%s pct=%s prod=%s categ=%s' % (
                it.id, it.applied_on, it.compute_price,
                getattr(it, 'fixed_price', None), getattr(it, 'percent_price', None),
                it.product_tmpl_id.display_name if it.product_tmpl_id else False,
                it.categ_id.display_name if it.categ_id else False,
            ))
        if len(items) > 20:
            print('    ... (%s items más)' % (len(items) - 20))
else:
    print('  (product.pricelist no disponible)')

h('04B - PLANTILLAS DE PRESUPUESTO Y EQUIPOS DE VENTA')
if 'sale.order.template' in env:
    sub('sale.order.template')
    for st in env['sale.order.template'].with_context(active_test=False).search([]):
        print('  [id=%s] comp=%s active=%s name=%s' % (
            st.id, st.company_id.name if st.company_id else 'GLOBAL', st.active, st.name
        ))

if 'crm.team' in env:
    sub('crm.team')
    for t in env['crm.team'].with_context(active_test=False).search([]):
        print('  [id=%s] comp=%s active=%s name=%s members=%s' % (
            t.id, t.company_id.name if t.company_id else 'GLOBAL', t.active, t.name, t.member_ids.mapped('login')
        ))

h('04C - INVENTARIO (almacenes, ubicaciones, tipos de operación)')
if 'stock.warehouse' in env:
    sub('stock.warehouse')
    for w in env['stock.warehouse'].with_context(active_test=False).search([], order='company_id, id'):
        dump(w, names=['name', 'code', 'company_id', 'active', 'lot_stock_id', 'view_location_id', 'reception_steps', 'delivery_steps'])
    sub('stock.picking.type de %s' % company.name)
    for pt in env['stock.picking.type'].with_context(active_test=False).search([('company_id', '=', company.id)], order='sequence, id'):
        print('  [id=%-4s] code=%-10s seq_code=%-10s active=%-5s name=%s' % (
            pt.id, pt.code, pt.sequence_code, pt.active, pt.name
        ))
else:
    print('  (stock no instalado)')

h('04D - ESTADÍSTICAS DE DATOS MAESTROS Y TRANSACCIONALES')
for model in ('product.template', 'res.partner'):
    if model not in env:
        continue
    M = env[model].with_context(active_test=False)
    tot = M.search_count([])
    shared = M.search_count([('company_id', '=', False)])
    beton_cnt = M.search_count([('company_id', '=', company.id)])
    print('  %-20s total=%-6s sin_compania=%-6s solo_%s=%-6s' % (model, tot, shared, company.name, beton_cnt))

for model in ('sale.order', 'purchase.order', 'account.move', 'account.payment', 'stock.picking'):
    if model not in env:
        continue
    M = env[model].with_context(active_test=False)
    tot = M.search_count([])
    beton_cnt = M.search_count([('company_id', '=', company.id)]) if has_field(model, 'company_id') else 'N/A'
    print('  %-20s total=%-6s en_%s=%s' % (model, tot, company.name, beton_cnt))
__EOF_AUDIT__
cat > ~/tmp/auditoria_bs51/scripts/05_usuarios_y_automatizaciones.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 05 - Usuarios, grupos de permisos, reglas multi-compañía, automatizaciones y código custom

company = get_company()
h('05 - USUARIOS INTERNOS (res.users, share=False)')
users = env['res.users'].with_context(active_test=False).search([('share', '=', False)], order='id')
group_field = 'group_ids' if has_field('res.users', 'group_ids') else 'groups_id'
print('Total usuarios internos: %s (campo de grupos: %s)' % (len(users), group_field))

has_cat = has_field('res.groups', 'category_id')
has_priv = has_field('res.groups', 'privilege_id')

def grp_cat(g):
    if has_cat and g.category_id:
        return g.category_id.name or ''
    if has_priv and g.privilege_id:
        return g.privilege_id.name or ''
    return 'Extra'

for u in users:
    grps = u[group_field]
    cat_grps = []
    for g in grps.sorted(lambda x: (grp_cat(x), x.id)):
        cat = grp_cat(g)
        if any(k in cat.lower() for k in ('accounting', 'invoicing', 'contab', 'factur', 'sales', 'venta', 'purchase', 'compra', 'inventory', 'stock', 'point of sale', 'punto de venta', 'admin', 'ajustes')):
            cat_grps.append('%s: %s (id=%s)' % (cat, g.name, g.id))
    sub('[id=%s] login=%s | name=%s | active=%s' % (u.id, u.login, u.name, u.active))
    print('  company_id=%s | company_ids=%s' % (
        '%s (id=%s)' % (u.company_id.name, u.company_id.id) if u.company_id else False,
        [(c.id, c.name) for c in u.company_ids],
    ))
    print('  grupos clave (%s de %s totales):' % (len(cat_grps), len(grps)))
    for cg in cat_grps:
        print('    - %s' % cg)

h('05B - AUTOMATIZACIONES, ACCIONES DE SERVIDOR Y CRONS CUSTOM')
if 'base.automation' in env:
    sub('base.automation')
    for a in env['base.automation'].with_context(active_test=False).search([]):
        print('  [id=%s] active=%s model=%s trigger=%s name=%s' % (
            a.id, a.active, a.model_id.model, a.trigger, a.name
        ))

sub('ir.actions.server (state=code)')
for sa in env['ir.actions.server'].search([('state', '=', 'code')]):
    print('  [id=%s] model=%s name=%s' % (sa.id, sa.model_id.model, sa.name))
    if sa.code:
        print('    code: %s' % sa.code.replace('\n', ' | ')[:250])

sub('ir.cron activos/custom')
for cr in env['ir.cron'].with_context(active_test=False).search([]):
    if 'x_' in (cr.name or '').lower() or (cr.model_id.model in ('account.move', 'account.journal', 'res.company')):
        print('  [id=%s] active=%s model=%s interval=%s%s name=%s' % (
            cr.id, cr.active, cr.model_id.model, cr.interval_number, cr.interval_type, cr.name
        ))

h('05C - REGLAS DE REGISTRO (ir.rule) PERSONALIZADAS O SOBRE MODELOS CLAVE')
rules = env['ir.rule'].with_context(active_test=False).search([
    ('model_id.model', 'in', ['res.company', 'account.journal', 'account.move', 'account.payment', 'account.account', 'product.pricelist', 'sale.order', 'purchase.order', 'res.partner', 'product.template'])
], order='model_id, id')
for r in rules:
    print('  [id=%-4s] model=%-20s active=%-5s global=%-5s name=%s | dom=%s' % (
        r.id, r.model_id.model, r.active, r.global_flag if has_field('ir.rule', 'global_flag') else getattr(r, 'global', None),
        r.name, r.domain_force
    ))

h('05D - OVERRIDES CUSTOM EN /src/user/ (MRO)')
method_sources('res.company', ['create', 'write', '_get_chart_template_mapping'])
method_sources('account.journal', ['create', 'write', 'unlink'])
method_sources('account.move', ['_post', '_get_last_sequence', 'action_post'])
method_sources('account.payment', ['action_post', '_get_valid_payment_account_types'])
method_sources('sale.order', ['action_confirm', '_prepare_invoice'])

h('05E - GRUPOS DE SEGURIDAD RELEVANTES DISPONIBLES')
all_grps = env['res.groups'].search([], order='id')
ext_ids = safe(all_grps.get_external_id) or {}
for g in all_grps:
    cat = grp_cat(g)
    if any(k in cat.lower() for k in ('accounting', 'invoicing', 'contab', 'factur', 'sales', 'venta', 'purchase', 'compra', 'inventory', 'stock', 'point of sale', 'punto de venta', 'admin', 'ajustes')):
        xmlid = ext_ids.get(g.id, '')
        print('  [id=%-4s] %-25s | %-35s | %s' % (g.id, cat[:25], (g.name or '')[:35], xmlid))
__EOF_AUDIT__
chmod +x ~/tmp/auditoria_bs51/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/auditoria_bs51:'; ls -R ~/tmp/auditoria_bs51 | head -50

#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/auditoria_completa
mkdir -p ~/tmp/auditoria_completa/scripts && cd ~/tmp/auditoria_completa
cat > ~/tmp/auditoria_completa/run_all.sh <<'__EOF_AUDIT__'
#!/bin/bash
# Ejecuta todos los scripts scripts/[0-9]*.py con odoo-bin shell y genera un zip con los .txt resultantes.
# Uso:  bash ~/tmp/auditoria_completa/run_all.sh                 (usa $PGDATABASE o el odoo.conf del build)
#       DB=nombre_base bash ~/tmp/auditoria_completa/run_all.sh
#       LOG_PATTERN='afip|wsfe' bash ~/tmp/auditoria_completa/run_all.sh   (filtra ~/logs/odoo.log* con ese regex)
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
cat > ~/tmp/auditoria_completa/scripts/_lib.py <<'__EOF_AUDIT__'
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
COMPANY_NAME = os.environ.get('COMPANY_NAME', 'JUMP')   # ilike sobre res.company.name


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
        print('!! No se encontró compañía ilike %r, uso todas' % name)
        return env['res.company'].search([])
    return companies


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
__EOF_AUDIT__
cat > ~/tmp/auditoria_completa/scripts/01_diarios_y_ultimos_arca.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
h('01 - DIARIOS DE VENTA ELECTRÓNICOS Y ÚLTIMOS NÚMEROS ODOO VS ARCA')

companies = get_company()
print('Compañías encontradas: %s' % [(c.id, c.name, c.vat) for c in companies])

Move = env['account.move']
DocType = env['l10n_latam.document.type']

for comp in companies:
    sub('Compañía: %s (id=%s)' % (comp.name, comp.id))
    env_ar = comp.l10n_ar_afip_ws_environment if has_field('res.company', 'l10n_ar_afip_ws_environment') else '?'
    print('  Ambiente WS ARCA: %s' % env_ar)

    journals = env['account.journal'].with_company(comp).search([
        ('company_id', '=', comp.id),
        ('type', '=', 'sale'),
    ], order='id')

    for j in journals:
        use_docs = j.l10n_latam_use_documents if has_field('account.journal', 'l10n_latam_use_documents') else False
        pos_num = j.l10n_ar_afip_pos_number if has_field('account.journal', 'l10n_ar_afip_pos_number') else None
        pos_sys = j.l10n_ar_afip_pos_system if has_field('account.journal', 'l10n_ar_afip_pos_system') else None
        ws = j.l10n_ar_afip_ws if has_field('account.journal', 'l10n_ar_afip_ws') else None
        print('\n  Diario [%s] %s | use_docs=%s | PdV=%s | sistema=%s | ws=%s' % (
            j.id, j.name, use_docs, pos_num, pos_sys, ws))

        if not use_docs or not pos_num:
            continue

        # Últimos comprobantes en Odoo por tipo de documento
        posted = Move.search([
            ('journal_id', '=', j.id),
            ('state', '=', 'posted'),
            ('move_type', 'in', ('out_invoice', 'out_refund')),
        ])
        by_dt = {}
        for m in posted:
            dt = m.l10n_latam_document_type_id
            if not dt:
                continue
            by_dt.setdefault(dt, []).append(m)

        for dt, moves in sorted(by_dt.items(), key=lambda x: int(x[0].code or 0)):
            moves_sorted = sorted(moves, key=lambda r: (r.name or '', r.id))
            last_m = moves_sorted[-1]
            print('    Odoo -> DocType [%s] %s: %d comprobantes | último=%s (fecha=%s, CAE=%s)' % (
                dt.code, dt.name, len(moves), last_m.name, last_m.invoice_date,
                last_m.l10n_ar_afip_auth_code if has_field('account.move', 'l10n_ar_afip_auth_code') else '?'))

        # Consulta en vivo a ARCA si es WSFE
        if ws == 'wsfe':
            def _check_arca():
                conn = comp._l10n_ar_get_connection('wsfe')
                client, auth = conn._get_client()[:2]
                # Consultar códigos activos en el diario + los estándar A/B (1,2,3,6,7,8)
                codes = sorted(set([int(dt.code) for dt in by_dt if dt.code and dt.code.isdigit()] + [1, 2, 3, 6, 7, 8]))
                for code in codes:
                    res = client.service.FECompUltimoAutorizado(auth, int(pos_num), code)
                    errs = getattr(res, 'Errors', None)
                    cbte = getattr(res, 'CbteNro', None)
                    if errs:
                        print('    ARCA -> PdV %s CbteTipo %s: ERROR %s' % (pos_num, code, errs))
                    elif cbte or code in [int(dt.code) for dt in by_dt if dt.code and dt.code.isdigit()]:
                        print('    ARCA -> PdV %s CbteTipo %s: UltimoAutorizado = %s' % (pos_num, code, cbte))
                env.cr.commit()  # Persiste token WSAA para no perderlo
            safe(_check_arca)
__EOF_AUDIT__
cat > ~/tmp/auditoria_completa/scripts/02_facturas_sin_cae_y_anomalias.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
import re

h('02 - AUDITORÍA DE FACTURAS SIN CAE, BORRADORES NUMERADOS, DUPLICADOS Y HUECOS')

companies = get_company()
Move = env['account.move']

def parse_num(name):
    if not name:
        return None
    m = re.search(r'(\d+)-(\d+)$', name.strip())
    return (int(m.group(1)), int(m.group(2))) if m else None

for comp in companies:
    sub('Compañía: %s (id=%s)' % (comp.name, comp.id))
    elec_journals = env['account.journal'].with_company(comp).search([
        ('company_id', '=', comp.id),
        ('type', '=', 'sale'),
        ('l10n_latam_use_documents', '=', True),
    ])
    # Filtrar solo diarios con PdV configurado (electrónicos/fiscales)
    pos_journals = elec_journals.filtered(lambda j: j.l10n_ar_afip_pos_number)
    print('Diarios con PdV: %s' % [(j.id, j.name, j.l10n_ar_afip_pos_number, j.l10n_ar_afip_ws) for j in pos_journals])

    # 1. Publicadas sin CAE o con resultado != A
    sub('1) Comprobantes PUBLICADOS sin CAE o con resultado ARCA != A')
    ws_journals = pos_journals.filtered(lambda j: j.l10n_ar_afip_ws)
    no_cae = Move.search([
        ('journal_id', 'in', ws_journals.ids),
        ('move_type', 'in', ('out_invoice', 'out_refund')),
        ('state', '=', 'posted'),
        '|',
        ('l10n_ar_afip_auth_code', '=', False),
        ('l10n_ar_afip_result', '!=', 'A'),
    ], order='journal_id, invoice_date, name, id')
    print('Total encontrados: %d' % len(no_cae))
    for m in no_cae:
        print('  id=%-6s | %-20s | %-10s | %s | %-30s | $%10.2f | CAE=%s | res=%s | origen=%s' % (
            m.id, m.name, m.invoice_date, m.l10n_latam_document_type_id.code or '?',
            (m.partner_id.name or '')[:30], m.amount_total,
            m.l10n_ar_afip_auth_code or 'VACIO', m.l10n_ar_afip_result or 'VACIO',
            m.invoice_origin or '-'
        ))

    # 2. Borradores o cancelados con número asignado o con CAE
    sub('2) Borradores / Cancelados con número asignado (!= "/") o con CAE')
    weird_drafts = Move.search([
        ('journal_id', 'in', pos_journals.ids),
        ('move_type', 'in', ('out_invoice', 'out_refund')),
        ('state', 'in', ('draft', 'cancel')),
        '|', '|',
        ('name', 'not in', (False, '/')),
        ('l10n_ar_afip_auth_code', '!=', False),
        ('invoice_origin', '!=', False),
    ], order='journal_id, state, invoice_date, id')
    # Separar: borradores con número/CAE vs borradores sin número de origen web
    with_num_or_cae = weird_drafts.filtered(lambda m: (m.name and m.name != '/') or m.l10n_ar_afip_auth_code)
    print('Borradores/Cancelados con número o CAE: %d' % len(with_num_or_cae))
    for m in with_num_or_cae:
        print('  id=%-6s | state=%-6s | %-20s | %-10s | %-30s | $%10.2f | CAE=%s | origen=%s' % (
            m.id, m.state, m.name, m.invoice_date, (m.partner_id.name or '')[:30],
            m.amount_total, m.l10n_ar_afip_auth_code or '-', m.invoice_origin or '-'
        ))

    drafts_no_num = weird_drafts.filtered(lambda m: m.state == 'draft' and (not m.name or m.name == '/') and not m.l10n_ar_afip_auth_code)
    print('Borradores sin número ("/") y sin CAE con origen: %d' % len(drafts_no_num))
    for m in drafts_no_num:
        print('  id=%-6s | %-10s | %-30s | $%10.2f | origen=%s | doc=%s(%s)' % (
            m.id, m.invoice_date or m.create_date.date(), (m.partner_id.name or '')[:30],
            m.amount_total, m.invoice_origin or '-',
            m.partner_id.l10n_latam_identification_type_id.l10n_ar_afip_code or '?',
            m.partner_id.vat or 'VACIO'
        ))

    # 3. Duplicados y huecos de secuencia en posted
    sub('3) Duplicados y huecos de secuencia en comprobantes PUBLICADOS')
    all_posted = Move.search([
        ('journal_id', 'in', pos_journals.ids),
        ('move_type', 'in', ('out_invoice', 'out_refund')),
        ('state', '=', 'posted'),
    ], order='id')

    groups = {}
    for m in all_posted:
        parsed = parse_num(m.name)
        if not parsed:
            continue
        key = (m.journal_id.id, m.journal_id.name, m.l10n_latam_document_type_id.code or '?', m.l10n_latam_document_type_id.name or '?', parsed[0])
        groups.setdefault(key, []).append((parsed[1], m))

    for (jid, jname, dcode, dname, pdv), items in sorted(groups.items()):
        nums = [n for n, _ in items]
        seen = {}
        dups = []
        for n, m in items:
            if n in seen:
                dups.append((n, seen[n].id, m.id))
            else:
                seen[n] = m
        min_n, max_n = min(nums), max(nums)
        missing = sorted(set(range(min_n, max_n + 1)) - set(nums))
        print('  Diario [%s] %s | Doc %s (%s) | PdV %05d | cant=%d | rango=%d..%d | duplicados=%d | huecos=%d' % (
            jid, jname, dcode, dname, pdv, len(items), min_n, max_n, len(dups), len(missing)
        ))
        if dups:
            print('    DUPLICADOS: %s' % dups)
        if missing:
            print('    HUECOS (primeros 50): %s' % missing[:50])
__EOF_AUDIT__
cat > ~/tmp/auditoria_completa/scripts/03_pagos_web_sin_conciliar.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
h('03 - AUDITORÍA DE PAGOS WEB CONFIRMADOS VS FACTURAS "SIN PAGAR" O SIN FACTURA')

companies = get_company()
PaymentTx = env['payment.transaction']
Move = env['account.move']

for comp in companies:
    sub('Compañía: %s (id=%s)' % (comp.name, comp.id))

    # 1) Facturas de venta publicadas en estado not_paid / partial que provienen de órdenes web o tienen payment.transaction done
    tx_done = PaymentTx.search([
        ('company_id', '=', comp.id),
        ('state', '=', 'done'),
    ], order='create_date, id')
    print('Total payment.transaction en estado DONE: %d' % len(tx_done))

    sin_pago_en_factura = []
    sin_factura_o_borrador = []

    for tx in tx_done:
        invs = tx.invoice_ids.filtered(lambda m: m.move_type == 'out_invoice')
        # Si la tx no tiene invoice_ids directo, buscar por sale_order_ids
        if not invs and tx.sale_order_ids:
            invs = tx.sale_order_ids.mapped('invoice_ids').filtered(lambda m: m.move_type == 'out_invoice')

        if not invs:
            if tx.sale_order_ids:
                sin_factura_o_borrador.append((tx, None, 'SIN_FACTURA'))
            continue

        for inv in invs:
            if inv.state == 'draft':
                sin_factura_o_borrador.append((tx, inv, 'FACTURA_BORRADOR'))
            elif inv.state == 'posted' and inv.payment_state in ('not_paid', 'partial'):
                sin_pago_en_factura.append((tx, inv))

    sub('1) Transacciones DONE cuya factura está PUBLICADA pero "Sin pagar" / "Parcial": %d' % len(sin_pago_en_factura))
    by_month = {}
    for tx, inv in sin_pago_en_factura:
        ym = str(inv.invoice_date or tx.create_date.date())[:7]
        by_month.setdefault(ym, []).append((tx, inv))
    print('Resumen por mes: %s' % {k: len(v) for k, v in sorted(by_month.items())})

    for tx, inv in sin_pago_en_factura:
        print('  tx=%-18s ($%10.2f, %s, prov=%s) | inv=%-20s (id=%s, %s, $%10.2f, pay_state=%s) | cliente=%s | SO=%s' % (
            tx.reference, tx.amount, tx.create_date.date(), tx.provider_id.name,
            inv.name, inv.id, inv.invoice_date, inv.amount_total, inv.payment_state,
            (inv.partner_id.name or '')[:28], ','.join(tx.sale_order_ids.mapped('name'))
        ))

    sub('2) Transacciones DONE con SO pero sin factura o factura en borrador: %d' % len(sin_factura_o_borrador))
    for tx, inv, motivo in sin_factura_o_borrador:
        print('  %-17s | tx=%-18s ($%10.2f, %s) | SO=%s (%s) | inv=%s | cliente=%s' % (
            motivo, tx.reference, tx.amount, tx.create_date.date(),
            ','.join(tx.sale_order_ids.mapped('name')),
            ','.join(tx.sale_order_ids.mapped('state')),
            ('%s(id=%s)' % (inv.name, inv.id)) if inv else '-',
            (tx.partner_id.name or '')[:28]
        ))
__EOF_AUDIT__
cat > ~/tmp/auditoria_completa/scripts/04_resumen_facturacion.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
h('04 - RESUMEN GENERAL DE FACTURACIÓN POR DIARIO, DOCUMENTO Y ESTADO')

companies = get_company()
Move = env['account.move']

for comp in companies:
    sub('Compañía: %s (id=%s)' % (comp.name, comp.id))
    moves = Move.search([
        ('company_id', '=', comp.id),
        ('move_type', 'in', ('out_invoice', 'out_refund')),
    ])
    summary = {}
    for m in moves:
        jname = m.journal_id.name
        dcode = m.l10n_latam_document_type_id.code or '-'
        has_cae = bool(m.l10n_ar_afip_auth_code) if has_field('account.move', 'l10n_ar_afip_auth_code') else False
        key = (jname, dcode, m.state, has_cae)
        cnt, tot = summary.get(key, (0, 0.0))
        summary[key] = (cnt + 1, tot + m.amount_total)

    print('  %-32s | %-5s | %-8s | %-7s | %6s | %14s' % ('Diario', 'Doc', 'Estado', 'ConCAE', 'Cant', 'Total'))
    print('  ' + '-' * 84)
    for (jname, dcode, st, has_cae), (cnt, tot) in sorted(summary.items()):
        print('  %-32s | %-5s | %-8s | %-7s | %6d | %14.2f' % (
            jname[:32], dcode, st, 'SI' if has_cae else 'NO', cnt, tot
        ))
__EOF_AUDIT__
chmod +x ~/tmp/auditoria_completa/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/auditoria_completa:'; ls -R ~/tmp/auditoria_completa | head -50

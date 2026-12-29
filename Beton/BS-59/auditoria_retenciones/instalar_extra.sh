#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Actualiza 03 y agrega 05
mkdir -p ~/tmp/auditoria_retenciones/scripts && cd ~/tmp/auditoria_retenciones
cat > ~/tmp/auditoria_retenciones/scripts/03_uso_actual_y_riesgo_archivado.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 03 - Auditoría de uso actual de cada impuesto/retención/percepción + DRY-RUN de archivado (Odoo 19 compatible)

h('03 - USO ACTUAL DE IMPUESTOS Y RETENCIONES (SOLO LECTURA)')
Tax = env['account.tax'].with_context(active_test=False)
all_taxes = Tax.search([], order='company_id, active desc, type_tax_use, id')
cr = env.cr

def table_exists(tbl):
    cr.execute("SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name = %s)", (tbl,))
    return cr.fetchone()[0]

def col_exists(tbl, col):
    cr.execute("SELECT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = %s AND column_name = %s)", (tbl, col))
    return cr.fetchone()[0]

def sql_counts(query):
    cr.execute(query)
    return dict(cr.fetchall())

aml_tax_line = sql_counts("SELECT tax_line_id, COUNT(*) FROM account_move_line WHERE tax_line_id IS NOT NULL GROUP BY tax_line_id") if col_exists('account_move_line', 'tax_line_id') else {}
aml_rel = sql_counts("SELECT account_tax_id, COUNT(*) FROM account_move_line_account_tax_rel GROUP BY account_tax_id") if table_exists('account_move_line_account_tax_rel') else {}
prod_sale = sql_counts("SELECT tax_id, COUNT(*) FROM product_taxes_rel GROUP BY tax_id") if table_exists('product_taxes_rel') else {}
prod_purch = sql_counts("SELECT tax_id, COUNT(*) FROM product_supplier_taxes_rel GROUP BY tax_id") if table_exists('product_supplier_taxes_rel') else {}
sol_rel = sql_counts("SELECT account_tax_id, COUNT(*) FROM account_tax_sale_order_line_rel GROUP BY account_tax_id") if table_exists('account_tax_sale_order_line_rel') else {}
pol_rel = sql_counts("SELECT account_tax_id, COUNT(*) FROM account_tax_purchase_order_line_rel GROUP BY account_tax_id") if table_exists('account_tax_purchase_order_line_rel') else {}

fpos_src, fpos_dst = {}, {}
if table_exists('account_fiscal_position_tax'):
    fpos_src = sql_counts("SELECT tax_src_id, COUNT(*) FROM account_fiscal_position_tax WHERE tax_src_id IS NOT NULL GROUP BY tax_src_id")
    fpos_dst = sql_counts("SELECT tax_dest_id, COUNT(*) FROM account_fiscal_position_tax WHERE tax_dest_id IS NOT NULL GROUP BY tax_dest_id")

pay_wht = {}
for tbl, col in [
    ('l10n_ar_payment_withholding', 'tax_id'),
    ('l10n_ar_payment_register_withholding', 'tax_id'),
    ('account_payment', 'tax_withholding_id'),
]:
    if table_exists(tbl) and col_exists(tbl, col):
        counts = sql_counts("SELECT %s, COUNT(*) FROM %s WHERE %s IS NOT NULL GROUP BY %s" % (col, tbl, col, col))
        for k, v in counts.items():
            pay_wht[k] = pay_wht.get(k, 0) + v
        print('Tabla de pagos con retención: %s.%s (%s impuestos distintos)' % (tbl, col, len(counts)))

# Detectar TODAS las demás tablas con FK hacia account_tax (incluye Odoo 19 fiscal position m2m, res.partner, etc.)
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

sub('Resumen global')
used_cnt = 0
free_active_cnt = 0
for t in all_taxes:
    tid = t.id
    total = (aml_rel.get(tid, 0) + aml_tax_line.get(tid, 0) + pay_wht.get(tid, 0)
             + prod_sale.get(tid, 0) + prod_purch.get(tid, 0)
             + sol_rel.get(tid, 0) + pol_rel.get(tid, 0)
             + fpos_src.get(tid, 0) + fpos_dst.get(tid, 0))
    if total or extra_counts.get(tid):
        used_cnt += 1
    elif t.active:
        free_active_cnt += 1
print('Total: %s | Con alguna referencia: %s | Activos LIBRES (sin uso): %s' % (len(all_taxes), used_cnt, free_active_cnt))

sub('Matriz de uso por impuesto (solo los USADOS primero, luego LIBRES)')
rows_used, rows_free = [], []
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
    line = '  %5s | %3s | %-9s | r:%4s t:%4s | p:%4s | ps:%3s pp:%3s | so:%3s po:%3s | fp:%2s | %s | %s' % (
        tid, 'ACT' if t.active else 'ARC', (t.type_tax_use or '')[:9],
        u_aml_r, u_aml_t, u_pay, u_ps, u_pp, u_sol, u_pol, u_fp,
        u_ext or '-', t.name)
    if total or u_ext:
        rows_used.append(line)
    else:
        rows_free.append(line)

print('--- USADOS (%s) ---' % len(rows_used))
for l in rows_used:
    print(l)
print('--- LIBRES (%s) ---' % len(rows_free))
for l in rows_free:
    print(l)

h('03B - IMPUESTOS CONFIGURADOS COMO DEFAULT EN res.company / ir.default')
for c in get_companies():
    for fname in ('account_sale_tax_id', 'account_purchase_tax_id'):
        if has_field('res.company', fname):
            print('  company=%s | %s = %s' % (c.name, fname, fmt(c, fname)))

defs = env['ir.default'].search([('field_id.relation', '=', 'account.tax')])
for d in defs:
    print('  ir.default model=%s field=%s json=%s' % (d.field_id.model, d.field_id.name, d.json_value))

h('03C - DRY-RUN DE ARCHIVADO (active=False) + ROLLBACK')
print('IMPORTANTE: esta prueba corre con savepoint y rollback. NO modifica la base.')
try:
    with cr.savepoint():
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
cat > ~/tmp/auditoria_retenciones/scripts/05_padrones_l10n_ar_tax.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 05 - Inspección de soporte de padrones en l10n_ar_tax (Jujuy / Salta / etc.)
import inspect

h('05 - SOPORTE DE PADRONES EN l10n_ar_tax 19.0')
if 'res.company.jurisdiction.padron' in env:
    M = env['res.company.jurisdiction.padron']
    sub('Campos de res.company.jurisdiction.padron')
    for fname in sorted(M._fields):
        f = M._fields[fname]
        extra = ''
        if f.type == 'selection':
            extra = ' selection=%s' % (f.selection(M) if callable(f.selection) else f.selection)
        print('  %-35s %-15s%s' % (fname, f.type, extra))

    sub('Métodos de res.company.jurisdiction.padron (código en /src/user/)')
    for name in sorted(dir(M)):
        if any(k in name.lower() for k in ('padron', 'jujuy', 'salta', 'arba', 'agip', 'tucuman', 'santa', 'misiones', 'cordoba', 'import', 'download', 'descar', 'fetch', 'aliquot', 'get_')):
            attr = getattr(type(M), name, None)
            if callable(attr) and not name.startswith('__'):
                try:
                    path = (inspect.getsourcefile(attr) or '?').replace('\\', '/')
                except Exception:
                    path = '?'
                if '/src/user/' in path:
                    print('  %s  (%s)' % (name, path))
    sub('Jurisdicciones mencionadas en código de l10n_ar_tax')
    try:
        src_path = inspect.getsourcefile(type(M)).replace('\\', '/')
        print('Archivo principal:', src_path)
        import os
        base_dir = os.path.dirname(src_path)
        for fn in sorted(os.listdir(base_dir)):
            if fn.endswith('.py'):
                full = os.path.join(base_dir, fn)
                txt = open(full, encoding='utf-8', errors='ignore').read()
                hits = [w for w in ('jujuy', 'salta', 'arba', 'agip', 'tucuman', 'santa_fe', 'santafe', 'misiones', 'cordoba', 'entre_rios', 'mendoza', 'chaco', 'suss') if w in txt.lower()]
                if hits:
                    print('  %-40s -> %s' % (fn, ', '.join(hits)))
    except Exception as e:
        print('Error leyendo directorio:', e)
else:
    print('Modelo res.company.jurisdiction.padron NO existe')

sub('Escalas de Ganancias (l10n_ar.earnings.scale)')
if 'l10n_ar.earnings.scale' in env:
    for sc in env['l10n_ar.earnings.scale'].search([]):
        print('  id=%s | %s' % (sc.id, sc.display_name))
        for f in sorted(sc._fields):
            if f in ('name', 'line_ids', 'l10n_ar_code'):
                print('    %s: %s' % (f, fmt(sc, f)))
__EOF_AUDIT__
echo 'Actualizados 03 y 05 en ~/tmp/auditoria_retenciones'

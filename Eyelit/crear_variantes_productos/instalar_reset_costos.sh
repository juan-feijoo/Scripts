#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Instala ~/tmp/crear_variantes_productos/reset_costos_cero.py
mkdir -p ~/tmp/crear_variantes_productos
cat > ~/tmp/crear_variantes_productos/reset_costos_cero.py <<'__EOF_RESET_COST__'
# -*- coding: utf-8 -*-
"""
RESETEO OFICIAL DE COSTOS (standard_price -> 0.00) VÍA ORM EN ODOO 18
=====================================================================
Pone standard_price = 0.00 en todas las variantes de plantillas activas
(sin tocar productos históricos archivados *_OLD), pasando por el ORM de Odoo
para que stock.valuation.layer y Contabilidad (account.move) queden 100% cuadrados.

Controles por variables de entorno:
  - DRY_RUN=1 (defecto: simulación completa con ROLLBACK TO SAVEPOINT)
  - DRY_RUN=0 (commit definitivo en producción)
  - ALLOW_OPEN_POS=1 (solo si se decide correr con sesión de TPV abierta)

Uso en Odoo.sh:
  # 1) Simulación segura (ver asientos, cuentas y valoración resultante):
  echo "exec(open('$HOME/tmp/crear_variantes_productos/reset_costos_cero.py').read())" \
    | DRY_RUN=1 odoo-bin shell --no-http --log-level=warn

  # 2) Aplicación definitiva en producción:
  echo "exec(open('$HOME/tmp/crear_variantes_productos/reset_costos_cero.py').read())" \
    | DRY_RUN=0 odoo-bin shell --no-http --log-level=warn
"""
import os
import sys
from collections import defaultdict

DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() in ('1', 'true', 'yes')
ALLOW_OPEN_POS = os.environ.get('ALLOW_OPEN_POS', '0').strip().lower() in ('1', 'true', 'yes')
CHUNK_SIZE = 100


def h(title):
    print('\n' + '=' * 96)
    print(title)
    print('=' * 96)


def sub(title):
    print(f'\n--- {title} {"-" * max(0, 90 - len(title))}')


def run_reset_costs(env):
    h('RESETEO OFICIAL DE COSTOS (standard_price -> $0.00) VÍA ORM')
    print(f"[*] MODO: {'*** DRY-RUN (SIMULACIÓN CON ROLLBACK) ***' if DRY_RUN else '*** PRODUCCIÓN (COMMIT DEFINITIVO) ***'}")
    print(f"[*] BASE DE DATOS: {env.cr.dbname} | COMPAÑÍA: {env.company.name} (ID {env.company.id})")

    cr = env.cr
    cr.execute("SAVEPOINT reset_costos_cero_sp")

    def abort(msg):
        cr.execute("ROLLBACK TO SAVEPOINT reset_costos_cero_sp")
        print(f"\n!! ABORTADO CON ROLLBACK SEGURO: {msg}")
        sys.exit(1)

    Product = env['product.product']
    ProductAll = Product.with_context(active_test=False)
    SVL = env['stock.valuation.layer'] if 'stock.valuation.layer' in env else None
    AccountMove = env['account.move'] if 'account.move' in env else None

    # 0. Guardas de seguridad
    sub('0. Guardas de Seguridad y Foto Inicial')
    if 'pos.session' in env:
        open_sessions = env['pos.session'].search([('state', '!=', 'closed')])
        if open_sessions:
            print(f"[!] Sesiones TPV abiertas: {[(s.id, s.name, s.state) for s in open_sessions]}")
            if not DRY_RUN and not ALLOW_OPEN_POS:
                abort("Hay sesiones de TPV abiertas. Cerralas o ejecutá con ALLOW_OPEN_POS=1 DRY_RUN=0.")

    # Variantes activas + variantes archivadas pertenecientes a plantillas activas (excluye *_OLD)
    active_vars = Product.search([('active', '=', True)])
    archived_matrix_vars = ProductAll.search([
        ('active', '=', False),
        ('product_tmpl_id.active', '=', True),
    ])

    active_with_cost = active_vars.filtered(lambda p: abs(p.standard_price) > 0.000001)
    active_with_cost_and_stock = active_with_cost.filtered(lambda p: abs(p.qty_available) > 0.000001)
    archived_matrix_with_cost = archived_matrix_vars.filtered(lambda p: abs(p.standard_price) > 0.000001)

    print(f"[*] Variantes activas totales: {len(active_vars)}")
    print(f"    - Con costo != 0: {len(active_with_cost)} (con stock != 0: {len(active_with_cost_and_stock)})")
    print(f"[*] Variantes archivadas de plantillas activas (matriz) con costo != 0: {len(archived_matrix_with_cost)}")

    # Foto inicial de stock_valuation_layer y account_move
    max_svl_id_before = 0
    max_am_id_before = 0
    if SVL is not None:
        cr.execute("SELECT COALESCE(MAX(id), 0), count(*), COALESCE(SUM(quantity), 0), COALESCE(SUM(value), 0) FROM stock_valuation_layer WHERE company_id = %s;", (env.company.id,))
        max_svl_id_before, svl_cnt_before, svl_qty_before, svl_val_before = cr.fetchone()
        print(f"[*] SVL inicial (Cía {env.company.id}): {svl_cnt_before} capas | qty={svl_qty_before:,.2f} | valor=${svl_val_before:,.2f}")

        # Detectar si hay SVL con valor residual en productos archivados (_OLD)
        cr.execute("""
            SELECT count(*), COALESCE(SUM(svl.quantity), 0), COALESCE(SUM(svl.value), 0)
            FROM stock_valuation_layer svl
            JOIN product_product pp ON pp.id = svl.product_id
            WHERE svl.company_id = %s AND pp.active = FALSE;
        """, (env.company.id,))
        old_svl_cnt, old_svl_qty, old_svl_val = cr.fetchone()
        if old_svl_cnt:
            print(f"    [i] SVL en productos archivados (no se tocan): {old_svl_cnt} capas | qty={old_svl_qty:,.2f} | valor=${old_svl_val:,.2f}")

    if AccountMove is not None:
        cr.execute("SELECT COALESCE(MAX(id), 0) FROM account_move;")
        max_am_id_before = cr.fetchone()[0]

    # 1. Reseteo oficial vía ORM
    sub('1. Ejecución de standard_price = 0.00 vía ORM')
    target_vars = active_with_cost | archived_matrix_with_cost
    if not target_vars:
        print("[✓] No hay variantes con costo != 0. Nada que actualizar.")
        cr.execute("ROLLBACK TO SAVEPOINT reset_costos_cero_sp")
        return

    processed = 0
    target_list = list(target_vars)
    for i in range(0, len(target_list), CHUNK_SIZE):
        chunk_ids = [p.id for p in target_list[i:i + CHUNK_SIZE]]
        ProductAll.browse(chunk_ids).write({'standard_price': 0.0})
        processed += len(chunk_ids)
        print(f"  Progreso: {processed}/{len(target_list)} variantes actualizadas a $0.00...")

    env.flush_all()

    # 2. Auditoría de impacto en SVL y Contabilidad
    sub('2. Auditoría de Impacto (SVL y Asientos Contables Generados)')
    remaining_active_cost = Product.search([('active', '=', True)]).filtered(lambda p: abs(p.standard_price) > 0.000001)
    remaining_matrix_cost = ProductAll.search([('active', '=', False), ('product_tmpl_id.active', '=', True)]).filtered(lambda p: abs(p.standard_price) > 0.000001)
    print(f"  * Variantes activas aún con costo != 0: {len(remaining_active_cost)}")
    print(f"  * Variantes matriz archivadas aún con costo != 0: {len(remaining_matrix_cost)}")

    if SVL is not None:
        cr.execute("""
            SELECT count(*), COALESCE(SUM(quantity), 0), COALESCE(SUM(value), 0)
            FROM stock_valuation_layer
            WHERE company_id = %s AND id > %s;
        """, (env.company.id, max_svl_id_before))
        new_svl_cnt, new_svl_qty, new_svl_val = cr.fetchone()

        cr.execute("""
            SELECT count(*), COALESCE(SUM(quantity), 0), COALESCE(SUM(value), 0)
            FROM stock_valuation_layer
            WHERE company_id = %s;
        """, (env.company.id,))
        svl_cnt_after, svl_qty_after, svl_val_after = cr.fetchone()

        print(f"  * Nuevas capas SVL de revaluación creadas: {new_svl_cnt} | qty={new_svl_qty:,.2f} | valor=${new_svl_val:,.2f}")
        print(f"  * SVL total final (Cía {env.company.id}): {svl_cnt_after} capas | qty={svl_qty_after:,.2f} | valor=${svl_val_after:,.2f}")

        # Revisar si quedaron productos activos con value_svl residual != 0 (ej. desfase histórico previo)
        cr.execute("""
            SELECT pp.id, pp.default_code, COALESCE(SUM(svl.quantity), 0) AS qty, COALESCE(SUM(svl.value), 0) AS val
            FROM stock_valuation_layer svl
            JOIN product_product pp ON pp.id = svl.product_id
            WHERE svl.company_id = %s AND pp.active = TRUE
            GROUP BY pp.id, pp.default_code
            HAVING ABS(COALESCE(SUM(svl.value), 0)) > 0.01
            ORDER BY ABS(COALESCE(SUM(svl.value), 0)) DESC;
        """, (env.company.id,))
        residual_rows = cr.fetchall()
        print(f"  * Variantes activas con valor SVL residual != $0.00: {len(residual_rows)}")
        if residual_rows:
            tot_res = sum(r[3] for r in residual_rows)
            print(f"    [i] Suma residual en esas {len(residual_rows)} variantes: ${tot_res:,.2f} (muestra top 10):")
            for pid, sku, qty, val in residual_rows[:10]:
                print(f"        - Var {pid} [{sku}] | qty_svl={qty:,.2f} | value_svl=${val:,.2f}")

    if AccountMove is not None:
        new_moves = AccountMove.search([('id', '>', max_am_id_before), ('company_id', '=', env.company.id)])
        print(f"  * Asientos contables (account.move) generados: {len(new_moves)} (publicados: {len(new_moves.filtered(lambda m: m.state == 'posted'))})")
        if new_moves:
            by_account = defaultdict(lambda: [0.0, 0.0])
            for line in new_moves.line_ids:
                k = f"{line.account_id.code} {line.account_id.name}"
                by_account[k][0] += line.debit
                by_account[k][1] += line.credit
            print("    Resumen contable por cuenta (Debe / Haber):")
            for acc_label, (deb, cred) in sorted(by_account.items()):
                print(f"      - {acc_label}: Debe=${deb:,.2f} | Haber=${cred:,.2f}")

    if remaining_active_cost or remaining_matrix_cost:
        abort("Quedaron variantes con costo != 0 tras la actualización.")

    if DRY_RUN:
        cr.execute("ROLLBACK TO SAVEPOINT reset_costos_cero_sp")
        print("\n[✓] DRY-RUN COMPLETADO SIN ERRORES: ROLLBACK EJECUTADO (BD sin cambios).")
        print("    Para confirmar en producción:")
        print("    echo \"exec(open('$HOME/tmp/crear_variantes_productos/reset_costos_cero.py').read())\" | DRY_RUN=0 odoo-bin shell --no-http --log-level=warn")
    else:
        cr.execute("RELEASE SAVEPOINT reset_costos_cero_sp")
        env.cr.commit()
        print("\n[✓] ¡COSTOS RESETEADOS A $0.00 Y CONFIRMADOS CON COMMIT EN PRODUCCIÓN!")


if 'env' in globals():
    run_reset_costs(env)
__EOF_RESET_COST__
echo "Listo: ~/tmp/crear_variantes_productos/reset_costos_cero.py"
echo "Simular (DRY_RUN=1):"
echo "  echo \"exec(open('$HOME/tmp/crear_variantes_productos/reset_costos_cero.py').read())\" | DRY_RUN=1 odoo-bin shell --no-http --log-level=warn"

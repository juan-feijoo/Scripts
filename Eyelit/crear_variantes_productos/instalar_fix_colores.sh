#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Instala ~/tmp/crear_variantes_productos/fix_colores_atipicos.py
mkdir -p ~/tmp/crear_variantes_productos
cat > ~/tmp/crear_variantes_productos/fix_colores_atipicos.py <<'__EOF_FIX_COLOR__'
# -*- coding: utf-8 -*-
"""
FIX QUIRÚRGICO POST-MIGRACIÓN: LIMPIEZA DE 12 VALORES ATÍPICOS DEL ATRIBUTO 'color'
==================================================================================
Resuelve los 4 patrones detectados en producción (todos con stock 0.00 y 0 movimientos):
  1. Typos duplicados con punto extra ('.1', '.9'):
     - '4625P0A.12.XXL' (Tmpl 64709) -> ya existe '4625P0A12.XXL' (color 12, stock 1.0)
     - '3362X02.90.000' (Tmpl 64540) -> ya existe '3362X0290.000' (Tmpl 64541, color 90)
     Remapea reglas de precios faltantes a la variante hermana válida y elimina los duplicados.
  2. Misceláneos no-prenda ('0', '1'):
     - 69500.000 (Catalogo invierno), 69600.000 (CATALOGO VERANO),
       67801.1 y 67901.XS (Ventas varias)
     Los convierte a productos simples (sin atributos Talle/Color), conservando SKU, barcode y precios.
  3. Línea 'SH' de 2 letras ('H01', 'H12', 'H90', 'SH05', 'SH08', 'SH12', 'SH24', 'SH90'):
     - Consolida las 19 plantillas fragmentadas ((H01)/(H12)/(H90) y (SH0)/(SH1)/(SH2)/(SH9))
       en 11 plantillas limpias '<Nombre> (SH)' con colores reales de 2 cifras (01, 05, 08, 12, 24, 90),
       preservando SKUs, barcodes, impuestos, categorías POS y todas las reglas de listas de precios.
  4. Elimina los 12 valores basura de product.attribute.value (dejando 203 colores de 2 cifras).
  5. Opcional: cambia display_type del atributo 'color' si se pasa COLOR_DISPLAY_TYPE=pills|select.

Uso en Odoo.sh:
  # 1) Simulación segura (por defecto DRY_RUN=1, hace ROLLBACK):
  echo "exec(open('$HOME/tmp/crear_variantes_productos/fix_colores_atipicos.py').read())" | DRY_RUN=1 odoo-bin shell --no-http --log-level=warn

  # 2) Simulación cambiando además visualización de 'color' a Barra (pills):
  echo "exec(open('$HOME/tmp/crear_variantes_productos/fix_colores_atipicos.py').read())" | DRY_RUN=1 COLOR_DISPLAY_TYPE=pills odoo-bin shell --no-http --log-level=warn

  # 3) Aplicación definitiva en producción (COMMIT):
  echo "exec(open('$HOME/tmp/crear_variantes_productos/fix_colores_atipicos.py').read())" | DRY_RUN=0 odoo-bin shell --no-http --log-level=warn
"""
import os
import re
import sys
from collections import defaultdict

DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() in ('1', 'true', 'yes')
ALLOW_OPEN_POS = os.environ.get('ALLOW_OPEN_POS', '0').strip().lower() in ('1', 'true', 'yes')
COLOR_DISPLAY_TYPE = os.environ.get('COLOR_DISPLAY_TYPE', '').strip().lower()

DUPLICATE_DOT_VALUES = {'.1', '.9'}
SIMPLE_MISC_VALUES = {'0', '1'}
SH_LINE_VALUES = {'H01', 'H12', 'H90', 'SH05', 'SH08', 'SH12', 'SH24', 'SH90'}
TARGET_BAD_VALUES = DUPLICATE_DOT_VALUES | SIMPLE_MISC_VALUES | SH_LINE_VALUES

TALLE_MAP = {
    'XS0': 'XS', 'S00': 'S', 'M00': 'M', 'L00': 'L', 'XL0': 'XL', 'XXL': 'XXL',
    '3XL': '3XL', '4XL': '4XL', '5XL': '5XL', '6XL': '6XL',
    '000': 'U',
    '7/8': '7/8', '9/1': '9/10', '11/': '11/12', '13/': '13/14',
}

TALLE_ORDER_MAP = {
    'U': 0, '0': 0, '000': 0, 'UNICO': 0, 'ÚNICO': 0,
    'XXXS': 1, 'XXS': 2, 'XS': 3, 'S': 4, 'M': 5, 'L': 6,
    'XL': 7, 'XXL': 8, '2XL': 8, '3XL': 9, '4XL': 10, '5XL': 11, '6XL': 12,
}


def h(title):
    print('\n' + '=' * 96)
    print(title)
    print('=' * 96)


def sub(title):
    print(f'\n--- {title} {"-" * max(0, 90 - len(title))}')


def normalize_talle(suffix):
    s = (suffix or '').strip()
    if s in TALLE_MAP:
        return TALLE_MAP[s]
    if s.isdigit():
        return str(int(s))
    if s.endswith('0') and s[:-1].isalpha():
        return s[:-1]
    return s


def talle_sort_key(t):
    t_clean = (t or '').strip().upper()
    if t_clean in TALLE_ORDER_MAP:
        return (1, TALLE_ORDER_MAP[t_clean], t_clean)
    if t_clean.isdigit():
        return (2, int(t_clean), t_clean)
    if '/' in t_clean:
        prefix_num = t_clean.split('/')[0]
        if prefix_num.isdigit():
            return (3, int(prefix_num), t_clean)
    return (4, 0, t_clean)


def clean_base_name(name):
    n = (name or '').strip()
    return re.sub(r'(\s*\([A-Z0-9]+\))+\s*$', '', n).strip()


def parse_sh_sku(sku):
    """Parsea SKUs de línea SH (ej: '445SH01.3XL', '195SH90.038', '1948SH05.L00')."""
    s = (sku or '').strip()
    m = re.match(r'^(\d{3,4})(SH)([0-9A-Z]{2})\.(.+)$', s, re.IGNORECASE)
    if not m:
        return None
    art, linea, color, suffix = m.groups()
    return {
        'sku': s,
        'art': art,
        'linea': linea.upper(),
        'color': color.upper(),
        'talle': normalize_talle(suffix),
    }


def clean_duplicate_dot_sku(sku):
    """Quita el punto extra antes del código de color de 2 chars (ej: '4625P0A.12.XXL' -> '4625P0A12.XXL')."""
    s = (sku or '').strip()
    m = re.match(r'^([0-9A-Z]{7})\.([0-9A-Z]{2}\..+)$', s, re.IGNORECASE)
    if not m:
        return None
    return f"{m.group(1)}{m.group(2)}"


def run_fix(env):
    h('FIX QUIRÚRGICO DE VALORES ATÍPICOS EN ATRIBUTO COLOR')
    print(f"[*] MODO: {'*** DRY-RUN (SIMULACIÓN CON ROLLBACK) ***' if DRY_RUN else '*** PRODUCCIÓN (COMMIT DEFINITIVO) ***'}")
    print(f"[*] BASE DE DATOS: {env.cr.dbname} | COMPAÑÍA: {env.company.name} (ID {env.company.id})")
    if COLOR_DISPLAY_TYPE:
        print(f"[*] COLOR_DISPLAY_TYPE solicitado: '{COLOR_DISPLAY_TYPE}'")

    cr = env.cr
    cr.execute("SAVEPOINT fix_colores_atipicos_sp")

    def abort(msg):
        cr.execute("ROLLBACK TO SAVEPOINT fix_colores_atipicos_sp")
        print(f"\n!! ABORTADO CON ROLLBACK SEGURO: {msg}")
        sys.exit(1)

    active_langs = env['res.lang'].search([('active', '=', True)]).mapped('code')
    target_lang = next((l for l in ['es_AR', 'es_419', 'es_ES'] if l in active_langs), env.lang or 'en_US')
    print(f"[*] Idioma de trabajo: {target_lang} (activos: {active_langs})")

    Attribute = env['product.attribute'].with_context(lang=target_lang)
    AttrValue = env['product.attribute.value'].with_context(lang=target_lang)
    Template = env['product.template'].with_context(lang=target_lang)
    TemplateAll = Template.with_context(active_test=False)
    Product = env['product.product'].with_context(lang=target_lang)
    ProductAll = Product.with_context(active_test=False)
    PTAV = env['product.template.attribute.value'].with_context(active_test=False)
    PTAL = env['product.template.attribute.line'].with_context(active_test=False)
    PricelistItem = env['product.pricelist.item']

    # 0. Guardas de seguridad
    sub('0. Guardas de Seguridad')
    if 'pos.session' in env:
        open_sessions = env['pos.session'].search([('state', '!=', 'closed')])
        if open_sessions:
            print(f"[!] Sesiones TPV abiertas: {[(s.id, s.name, s.state) for s in open_sessions]}")
            if not DRY_RUN and not ALLOW_OPEN_POS:
                abort("Hay sesiones de TPV abiertas. Cerralas o ejecutá con ALLOW_OPEN_POS=1 DRY_RUN=0.")

    attr_color = Attribute.search([('name', '=ilike', 'color')], limit=1)
    attr_talle = Attribute.search([('name', '=ilike', 'talle')], limit=1)
    if not attr_color or not attr_talle:
        abort(f"No se encontraron atributos Color/Talle (color={attr_color}, talle={attr_talle}).")

    all_color_vals = AttrValue.search([('attribute_id', '=', attr_color.id)], order='name')
    atypical_vals = all_color_vals.filtered(lambda v: not re.fullmatch(r'[A-Za-z0-9]{2}', (v.name or '').strip()))
    unexpected_vals = atypical_vals.filtered(lambda v: v.name not in TARGET_BAD_VALUES)
    if unexpected_vals:
        abort(f"Se encontraron valores atípicos no contemplados: {[(v.id, v.name) for v in unexpected_vals]}")

    bad_vals = all_color_vals.filtered(lambda v: v.name in TARGET_BAD_VALUES)
    if not bad_vals:
        print("[✓] No quedan valores atípicos en el atributo 'color'. Nada que corregir.")
        cr.execute("ROLLBACK TO SAVEPOINT fix_colores_atipicos_sp")
        return

    print(f"[*] Valores atípicos encontrados ({len(bad_vals)}): {[v.name for v in bad_vals]}")

    bad_ptavs = PTAV.search([('product_attribute_value_id', 'in', bad_vals.ids)])
    bad_vars = ProductAll.search([('product_template_attribute_value_ids', 'in', bad_ptavs.ids)]) if bad_ptavs else ProductAll
    print(f"[*] Total variantes afectadas (activas + archivadas): {len(bad_vars)}")

    # Verificar 0 referencias transaccionales bloqueantes (stock/ventas/compras/contabilidad)
    blocking_models = [
        'stock.move', 'stock.move.line', 'stock.quant',
        'pos.order.line', 'sale.order.line', 'purchase.order.line', 'account.move.line',
    ]
    for model_name in blocking_models:
        if model_name in env and 'product_id' in env[model_name]._fields and bad_vars:
            cnt = env[model_name].search_count([('product_id', 'in', bad_vars.ids)])
            if cnt > 0:
                abort(f"Las variantes afectadas tienen {cnt} registros en '{model_name}'. No se puede hacer unlink automático.")

    # Detectar stock_valuation_layer (migradas desde productos viejos en 02_migracion_unificada_variantes.py)
    cr.execute("SELECT EXISTS (SELECT FROM information_schema.tables WHERE table_name = 'stock_valuation_layer');")
    has_svl = bool(cr.fetchone()[0])
    has_svl_tmpl_id = False
    initial_svl_count = 0
    if has_svl and bad_vars:
        cr.execute("""
            SELECT column_name
            FROM information_schema.columns
            WHERE table_name = 'stock_valuation_layer' AND column_name = 'product_tmpl_id';
        """)
        has_svl_tmpl_id = bool(cr.fetchone())
        cr.execute("SELECT count(*), COALESCE(SUM(quantity), 0), COALESCE(SUM(value), 0) FROM stock_valuation_layer WHERE product_id = ANY(%s);", (bad_vars.ids,))
        initial_svl_count, svl_qty_sum, svl_val_sum = cr.fetchone()
        archived_bad_vars = bad_vars.filtered(lambda v: not v.active)
        if archived_bad_vars:
            cr.execute("SELECT count(*) FROM stock_valuation_layer WHERE product_id = ANY(%s);", (archived_bad_vars.ids,))
            arch_svl = cr.fetchone()[0]
            if arch_svl > 0:
                abort(f"Se encontraron {arch_svl} filas en stock_valuation_layer sobre variantes archivadas sin SKU.")
        if initial_svl_count:
            print(f"[*] Capas históricas en stock_valuation_layer a remapear: {initial_svl_count} (qty neta={svl_qty_sum:,.2f}, valor neto=${svl_val_sum:,.2f})")

    # Pre-chequeo dinámico de TODAS las FKs NO ACTION / RESTRICT hacia product_product y product_template
    tmpls_to_unlink_precheck = []
    for t in bad_vars.mapped('product_tmpl_id'):
        other_act = t.product_variant_ids.filtered(lambda v: v.active and v.id not in bad_vars.ids)
        if not other_act:
            tmpls_to_unlink_precheck.append(t.id)

    cr.execute("""
        SELECT n.nspname, cls.relname, a.attname, ref_cls.relname
        FROM pg_constraint c
        JOIN pg_class cls ON cls.oid = c.conrelid
        JOIN pg_namespace n ON n.oid = cls.relnamespace
        JOIN pg_class ref_cls ON ref_cls.oid = c.confrelid
        JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY(c.conkey)
        WHERE c.contype = 'f'
          AND ref_cls.relname IN ('product_product', 'product_template')
          AND c.confdeltype IN ('a', 'r')
        ORDER BY cls.relname, a.attname;
    """)
    handled_fk_tables = {
        'stock_valuation_layer',
        'product_pricelist_item',
        'product_product',
        'product_template_attribute_line',
        'product_template_attribute_value',
        'product_variant_combination',
    }
    extra_fk_hits = []
    for schema_name, tbl_name, col_name, ref_tbl in cr.fetchall():
        if tbl_name in handled_fk_tables:
            continue
        target_ids = bad_vars.ids if ref_tbl == 'product_product' else tmpls_to_unlink_precheck
        if not target_ids:
            continue
        cr.execute(f'SELECT count(*) FROM "{schema_name}"."{tbl_name}" WHERE "{col_name}" = ANY(%s);', (target_ids,))
        cnt = cr.fetchone()[0]
        if cnt > 0:
            extra_fk_hits.append(f"{tbl_name}.{col_name} -> {ref_tbl}: {cnt} filas")
    if extra_fk_hits:
        abort("Otras tablas con FK RESTRICT/NO ACTION referencian estos registros:\n  - " + "\n  - ".join(extra_fk_hits))

    initial_pl_count = PricelistItem.search_count([('product_id', 'in', bad_vars.ids)]) if bad_vars else 0
    print(f"[✓] Pre-chequeo FK completo OK (0 bloqueantes). Reglas de precios: {initial_pl_count} | SVL a remapear: {initial_svl_count}")

    # Helpers internos
    talle_cache = {v.name: v.id for v in AttrValue.search([('attribute_id', '=', attr_talle.id)])}
    color_cache = {v.name: v.id for v in all_color_vals}

    def get_or_create_val(attr_id, val_name, cache):
        if val_name not in cache:
            rec = AttrValue.create({'name': val_name, 'attribute_id': attr_id})
            cache[val_name] = rec.id
            print(f"    + Creado valor '{val_name}' (ID {rec.id}) en atributo ID {attr_id}")
        return cache[val_name]

    def build_template_base_vals(src_tmpl, new_name):
        vals = {
            'name': new_name,
            'categ_id': src_tmpl.categ_id.id,
            'uom_id': src_tmpl.uom_id.id,
            'list_price': src_tmpl.list_price,
            'standard_price': src_tmpl.standard_price,
        }
        if 'uom_po_id' in Template._fields and src_tmpl.uom_po_id:
            vals['uom_po_id'] = src_tmpl.uom_po_id.id
        if 'taxes_id' in Template._fields:
            vals['taxes_id'] = [(6, 0, src_tmpl.taxes_id.ids)]
        if 'supplier_taxes_id' in Template._fields:
            vals['supplier_taxes_id'] = [(6, 0, src_tmpl.supplier_taxes_id.ids)]
        if 'sale_ok' in Template._fields:
            vals['sale_ok'] = src_tmpl.sale_ok
        if 'purchase_ok' in Template._fields:
            vals['purchase_ok'] = src_tmpl.purchase_ok
        if 'is_storable' in Template._fields:
            vals['is_storable'] = src_tmpl.is_storable
            vals['type'] = src_tmpl.type
        elif 'detailed_type' in Template._fields:
            vals['detailed_type'] = src_tmpl.detailed_type
            vals['type'] = src_tmpl.type
        else:
            vals['type'] = src_tmpl.type
        if 'available_in_pos' in Template._fields:
            vals['available_in_pos'] = src_tmpl.available_in_pos
        if 'pos_categ_ids' in Template._fields:
            vals['pos_categ_ids'] = [(6, 0, src_tmpl.pos_categ_ids.ids)]
        return vals

    stats = {
        'pl_remapped': 0,
        'pl_deduped_removed': 0,
        'svl_remapped': 0,
        'dups_removed_vars': 0,
        'dups_removed_tmpls': 0,
        'misc_converted': 0,
        'sh_old_tmpls_unlinked': 0,
        'sh_new_tmpls_created': 0,
        'sh_new_vars_active': 0,
        'vals_unlinked': 0,
    }

    def remap_variant_svl(old_vid, new_vid, new_tid):
        """Remapea capas históricas de valoración (stock_valuation_layer) hacia (new_vid, new_tid)."""
        if not has_svl:
            return 0
        env.flush_all()
        if has_svl_tmpl_id:
            cr.execute("""
                UPDATE stock_valuation_layer
                SET product_id = %s,
                    product_tmpl_id = %s
                WHERE product_id = %s;
            """, (new_vid, new_tid, old_vid))
        else:
            cr.execute("""
                UPDATE stock_valuation_layer
                SET product_id = %s
                WHERE product_id = %s;
            """, (new_vid, old_vid))
        moved = cr.rowcount
        if moved and 'stock.valuation.layer' in env:
            env['stock.valuation.layer'].invalidate_model()
        stats['svl_remapped'] += moved
        return moved

    def remap_variant_pricelist_items(old_vid, new_vid, new_tid):
        """Remapea reglas product_pricelist_item de old_vid hacia (new_vid, new_tid) sin duplicar."""
        env.flush_all()
        cr.execute("""
            WITH candidates AS (
                SELECT ppi.id, ppi.pricelist_id, ppi.min_quantity,
                       ROW_NUMBER() OVER (PARTITION BY ppi.pricelist_id, ppi.min_quantity ORDER BY ppi.id DESC) AS rn
                FROM product_pricelist_item ppi
                WHERE ppi.product_id = %s
            )
            UPDATE product_pricelist_item ppi
            SET applied_on = '0_product_variant',
                product_id = %s,
                product_tmpl_id = %s
            FROM candidates c
            WHERE ppi.id = c.id
              AND c.rn = 1
              AND NOT EXISTS (
                  SELECT 1 FROM product_pricelist_item ppi2
                  WHERE ppi2.pricelist_id = c.pricelist_id
                    AND ppi2.product_id = %s
                    AND ppi2.min_quantity = c.min_quantity
                    AND ppi2.id != c.id
              );
        """, (old_vid, new_vid, new_tid, new_vid))
        remapped = cr.rowcount

        cr.execute("DELETE FROM product_pricelist_item WHERE product_id = %s;", (old_vid,))
        deleted_dups = cr.rowcount

        PricelistItem.invalidate_model()
        stats['pl_remapped'] += remapped
        stats['pl_deduped_removed'] += deleted_dups
        return remapped, deleted_dups

    def remap_template_only_pricelist_items(old_tid, new_vid, new_tid):
        """Remapea eventuales reglas antiguas por product_tmpl_id sin product_id."""
        env.flush_all()
        cr.execute("""
            UPDATE product_pricelist_item ppi
            SET applied_on = '0_product_variant',
                product_id = %s,
                product_tmpl_id = %s
            WHERE ppi.product_tmpl_id = %s
              AND ppi.product_id IS NULL
              AND NOT EXISTS (
                  SELECT 1 FROM product_pricelist_item ppi2
                  WHERE ppi2.pricelist_id = ppi.pricelist_id
                    AND ppi2.product_id = %s
                    AND ppi2.min_quantity = ppi.min_quantity
              );
        """, (new_vid, new_tid, old_tid, new_vid))
        remapped = cr.rowcount
        cr.execute("DELETE FROM product_pricelist_item WHERE product_tmpl_id = %s AND product_id IS NULL;", (old_tid,))
        deleted_dups = cr.rowcount
        PricelistItem.invalidate_model()
        stats['pl_remapped'] += remapped
        stats['pl_deduped_removed'] += deleted_dups

    # =========================================================================
    # 1. TYPOS DUPLICADOS CON PUNTO EXTRA ('.1' y '.9')
    # =========================================================================
    sub('1. Limpieza de duplicados con punto extra (.1 y .9)')
    dot_vals = bad_vals.filtered(lambda v: v.name in DUPLICATE_DOT_VALUES)
    for val in dot_vals:
        val_ptavs = PTAV.search([('product_attribute_value_id', '=', val.id)])
        val_vars = ProductAll.search([('product_template_attribute_value_ids', 'in', val_ptavs.ids)]) if val_ptavs else ProductAll
        active_val_vars = val_vars.filtered(lambda p: p.active)

        tmpls_to_check = val_vars.mapped('product_tmpl_id')
        for old_v in active_val_vars:
            clean_sku = clean_duplicate_dot_sku(old_v.default_code)
            if not clean_sku:
                abort(f"No se pudo derivar SKU limpio desde {old_v.default_code!r} (Var {old_v.id}).")
            sibling = Product.search([('active', '=', True), ('default_code', '=', clean_sku)], limit=1)
            if not sibling:
                abort(f"No existe variante hermana activa con SKU {clean_sku!r} para {old_v.default_code!r}.")
            rem, ded = remap_variant_pricelist_items(old_v.id, sibling.id, sibling.product_tmpl_id.id)
            svl_m = remap_variant_svl(old_v.id, sibling.id, sibling.product_tmpl_id.id)
            print(f"  * [{val.name}] Var {old_v.id} ({old_v.default_code}) -> hermana Var {sibling.id} ({sibling.default_code}) | precios remapeados={rem}, dups={ded}, SVL={svl_m}")

        for tmpl in tmpls_to_check:
            other_active = tmpl.product_variant_ids.filtered(lambda v: v.active and v.id not in val_vars.ids)
            if not other_active:
                # Toda la plantilla era solo el duplicado (caso Tmpl 64540)
                if active_val_vars:
                    sibling = Product.search([
                        ('active', '=', True),
                        ('default_code', '=', clean_duplicate_dot_sku(active_val_vars[0].default_code)),
                    ], limit=1)
                    if sibling:
                        remap_template_only_pricelist_items(tmpl.id, sibling.id, sibling.product_tmpl_id.id)
                print(f"  - Eliminando plantilla duplicada Tmpl {tmpl.id} ({tmpl.name})")
                n_vars = len(tmpl.with_context(active_test=False).product_variant_ids)
                tmpl.unlink()
                stats['dups_removed_tmpls'] += 1
                stats['dups_removed_vars'] += n_vars
            else:
                # La plantilla tiene otras variantes válidas con stock (caso Tmpl 64709)
                tmpl_val_vars = val_vars.filtered(lambda v: v.product_tmpl_id.id == tmpl.id)
                archived_tmpl_val_vars = tmpl_val_vars.filtered(lambda v: not v.active)
                if archived_tmpl_val_vars:
                    env.flush_all()
                    cr.execute("DELETE FROM product_pricelist_item WHERE product_id = ANY(%s);", (archived_tmpl_val_vars.ids,))
                    stats['pl_deduped_removed'] += cr.rowcount
                    PricelistItem.invalidate_model()

                ptals = PTAL.search([
                    ('product_tmpl_id', '=', tmpl.id),
                    ('attribute_id', '=', attr_color.id),
                    ('value_ids', 'in', [val.id]),
                ])
                for ptal in ptals:
                    ptal.write({'value_ids': [(3, val.id)]})

                # Asegurar unlink definitivo de cualquier variante y PTAV residuales de este valor
                rem_ptavs = PTAV.search([
                    ('product_tmpl_id', '=', tmpl.id),
                    ('product_attribute_value_id', '=', val.id),
                ])
                rem_vars = tmpl_val_vars.exists()
                if rem_ptavs:
                    rem_vars |= ProductAll.search([('product_template_attribute_value_ids', 'in', rem_ptavs.ids)])
                if rem_vars:
                    env.flush_all()
                    cr.execute("DELETE FROM product_pricelist_item WHERE product_id = ANY(%s);", (rem_vars.ids,))
                    stats['pl_deduped_removed'] += cr.rowcount
                    PricelistItem.invalidate_model()
                    rem_vars.unlink()
                if rem_ptavs.exists():
                    rem_ptavs.exists().unlink()
                stats['dups_removed_vars'] += len(tmpl_val_vars)
                print(f"  - Quitado valor {val.name!r} de Tmpl {tmpl.id} ({tmpl.name}); sus otras {len(other_active)} variantes activas quedan intactas.")

    # =========================================================================
    # 2. MISCELÁNEOS NO-PRENDA ('0' y '1') -> PRODUCTOS SIMPLES
    # =========================================================================
    sub('2. Conversión de misceláneos (0 y 1) a productos simples')
    misc_vals = bad_vals.filtered(lambda v: v.name in SIMPLE_MISC_VALUES)
    misc_ptavs = PTAV.search([('product_attribute_value_id', 'in', misc_vals.ids)]) if misc_vals else PTAV
    misc_vars = ProductAll.search([('product_template_attribute_value_ids', 'in', misc_ptavs.ids)]) if misc_ptavs else ProductAll
    misc_tmpls = misc_vars.mapped('product_tmpl_id')

    for old_tmpl in misc_tmpls:
        old_active_vars = old_tmpl.product_variant_ids.filtered(lambda v: v.active)
        if len(old_active_vars) != 1:
            abort(f"Se esperaba 1 variante activa en misceláneo Tmpl {old_tmpl.id} ({old_tmpl.name}), encontradas {len(old_active_vars)}.")
        old_v = old_active_vars[0]
        orig_code = old_v.default_code
        orig_barcode = old_v.barcode
        orig_cost = old_v.standard_price
        orig_name_es = old_tmpl.with_context(lang=target_lang).name

        # Liberar barcode antes de crear el producto simple limpio
        env.flush_all()
        if orig_barcode:
            cr.execute("UPDATE product_product SET barcode = %s WHERE id = %s;", (f"{orig_barcode}__TMP_FIX", old_v.id))
            ProductAll.invalidate_model()

        new_tmpl = Template.create(build_template_base_vals(old_tmpl, orig_name_es))
        if 'en_US' in active_langs and target_lang != 'en_US':
            new_tmpl.with_context(lang='en_US').write({'name': orig_name_es})

        new_v = new_tmpl.product_variant_id
        new_v.write({
            'default_code': orig_code,
            'barcode': orig_barcode,
            'standard_price': orig_cost,
        })

        rem, ded = remap_variant_pricelist_items(old_v.id, new_v.id, new_tmpl.id)
        remap_template_only_pricelist_items(old_tmpl.id, new_v.id, new_tmpl.id)
        svl_m = remap_variant_svl(old_v.id, new_v.id, new_tmpl.id)
        old_tmpl.unlink()
        stats['misc_converted'] += 1
        print(f"  + Producto simple Tmpl {new_tmpl.id} / Var {new_v.id}: '{orig_name_es}' | SKU={orig_code!r} | precios={rem} (dups={ded}) | SVL={svl_m}")

    # =========================================================================
    # 3. CONSOLIDACIÓN DE LÍNEA 'SH' (H01..H90, SH05..SH90) -> PLANTILLAS (SH)
    # =========================================================================
    sub('3. Consolidación de línea SH en plantillas limpias con colores de 2 cifras')
    sh_vals = bad_vals.filtered(lambda v: v.name in SH_LINE_VALUES)
    sh_ptavs = PTAV.search([('product_attribute_value_id', 'in', sh_vals.ids)]) if sh_vals else PTAV
    sh_all_vars = ProductAll.search([('product_template_attribute_value_ids', 'in', sh_ptavs.ids)]) if sh_ptavs else ProductAll
    sh_active_vars = sh_all_vars.filtered(lambda v: v.active)
    sh_old_tmpls = sh_all_vars.mapped('product_tmpl_id')

    # Verificar que ninguna plantilla vieja SH contenga variantes activas fuera del lote
    for t in sh_old_tmpls:
        outside = t.product_variant_ids.filtered(lambda v: v.active and v.id not in sh_active_vars.ids)
        if outside:
            abort(f"Plantilla SH Tmpl {t.id} ({t.name}) contiene variantes fuera del lote SH: {outside.mapped('default_code')}")

    sh_families = defaultdict(list)
    for v in sh_active_vars:
        parsed = parse_sh_sku(v.default_code)
        if not parsed:
            abort(f"SKU SH no coincide con patrón esperado: Var {v.id} SKU={v.default_code!r}")
        base_name = clean_base_name(v.product_tmpl_id.with_context(lang=target_lang).name)
        parsed.update({
            'old_var': v,
            'old_vid': v.id,
            'old_tmpl': v.product_tmpl_id,
            'old_tid': v.product_tmpl_id.id,
            'barcode': v.barcode,
            'standard_price': v.standard_price,
            'base_name': base_name,
        })
        sh_families[(parsed['art'], parsed['linea'], base_name)].append(parsed)

    print(f"[*] Plantillas viejas SH a consolidar: {len(sh_old_tmpls)} -> {len(sh_families)} plantillas limpias ({len(sh_active_vars)} variantes activas)")

    # Liberar barcodes de todas las variantes viejas SH antes de crear las nuevas
    if sh_all_vars:
        env.flush_all()
        cr.execute("""
            UPDATE product_product
            SET barcode = barcode || '__TMP_FIX'
            WHERE id = ANY(%s) AND barcode IS NOT NULL;
        """, (sh_all_vars.ids,))
        ProductAll.invalidate_model()

    mapped_sh_old_vids = set()
    created_sh_tmpls = Template

    for (art, linea, base_name), items in sorted(sh_families.items()):
        tmpl_name = f"{base_name} ({linea})"
        sample_tmpl = items[0]['old_tmpl']

        unique_talles = sorted(list(dict.fromkeys(it['talle'] for it in items)), key=talle_sort_key)
        unique_colors = sorted(list(dict.fromkeys(it['color'] for it in items)))

        talle_val_ids = [get_or_create_val(attr_talle.id, t, talle_cache) for t in unique_talles]
        color_val_ids = [get_or_create_val(attr_color.id, c, color_cache) for c in unique_colors]

        t_vals = build_template_base_vals(sample_tmpl, tmpl_name)
        t_vals['attribute_line_ids'] = [
            (0, 0, {'attribute_id': attr_talle.id, 'value_ids': [(6, 0, talle_val_ids)]}),
            (0, 0, {'attribute_id': attr_color.id, 'value_ids': [(6, 0, color_val_ids)]}),
        ]
        new_tmpl = Template.create(t_vals)
        if 'en_US' in active_langs and target_lang != 'en_US':
            new_tmpl.with_context(lang='en_US').write({'name': tmpl_name})
        created_sh_tmpls |= new_tmpl
        stats['sh_new_tmpls_created'] += 1

        by_tc = {}
        for it in items:
            key = (it['talle'], it['color'])
            if key in by_tc:
                abort(f"Colisión (talle, color)={key} dentro de familia {(art, linea, base_name)}: {by_tc[key]['sku']} vs {it['sku']}")
            by_tc[key] = it

        matched_here = 0
        archived_here = 0
        for variant in new_tmpl.product_variant_ids:
            v_talle = None
            v_color = None
            for ptav in variant.product_template_attribute_value_ids:
                if ptav.attribute_id.id == attr_talle.id:
                    v_talle = ptav.product_attribute_value_id.name
                elif ptav.attribute_id.id == attr_color.id:
                    v_color = ptav.product_attribute_value_id.name

            it = by_tc.get((v_talle, v_color))
            if it:
                variant.write({
                    'default_code': it['sku'],
                    'barcode': it['barcode'],
                    'standard_price': it['standard_price'],
                })
                remap_variant_pricelist_items(it['old_vid'], variant.id, new_tmpl.id)
                remap_variant_svl(it['old_vid'], variant.id, new_tmpl.id)
                mapped_sh_old_vids.add(it['old_vid'])
                matched_here += 1
                stats['sh_new_vars_active'] += 1
            else:
                variant.write({'active': False})
                archived_here += 1

        # Remapear eventuales reglas template-only de las plantillas viejas de esta familia
        old_family_tids = {it['old_tid'] for it in items}
        first_new_v = new_tmpl.product_variant_ids.filtered(lambda v: v.active)[:1]
        if first_new_v:
            for otid in old_family_tids:
                remap_template_only_pricelist_items(otid, first_new_v.id, new_tmpl.id)

        print(f"  + [{art}] Tmpl {new_tmpl.id} '{tmpl_name}' | colores={unique_colors} | talles={unique_talles} | activas={matched_here}, archivadas={archived_here}")

    if mapped_sh_old_vids != set(sh_active_vars.ids):
        missing = set(sh_active_vars.ids) - mapped_sh_old_vids
        abort(f"Quedaron variantes SH sin mapear: {missing}")

    # Verificar 0 reglas de precios restantes en variantes viejas SH y eliminar las 19 plantillas viejas
    rem_pl_sh = PricelistItem.search_count([('product_id', 'in', sh_all_vars.ids)])
    if rem_pl_sh > 0:
        abort(f"Quedaron {rem_pl_sh} reglas de precios apuntando a variantes viejas SH antes del unlink.")

    stats['sh_old_tmpls_unlinked'] = len(sh_old_tmpls)
    sh_old_tmpls.unlink()
    print(f"  [✓] Eliminadas {stats['sh_old_tmpls_unlinked']} plantillas fragmentadas SH.")

    # =========================================================================
    # 4. ELIMINAR LOS 12 VALORES ATÍPICOS DE product.attribute.value
    # =========================================================================
    sub('4. Eliminación de los 12 valores atípicos del atributo color')
    env.flush_all()
    PTAL.invalidate_model()
    PTAV.invalidate_model()
    AttrValue.invalidate_model()

    for val in bad_vals:
        cnt_ptal = PTAL.search_count([('attribute_id', '=', attr_color.id), ('value_ids', 'in', [val.id])])
        cnt_ptav = PTAV.search_count([('product_attribute_value_id', '=', val.id)])
        if cnt_ptal > 0 or cnt_ptav > 0:
            abort(f"El valor {val.name!r} (ID {val.id}) aún tiene referencias: PTAL={cnt_ptal}, PTAV={cnt_ptav}.")
        v_name, v_id = val.name, val.id
        val.unlink()
        stats['vals_unlinked'] += 1
        print(f"  - Eliminado valor de color {v_name!r} (ID {v_id})")

    # =========================================================================
    # 5. CAMBIO OPCIONAL DE DISPLAY_TYPE EN ATRIBUTO COLOR
    # =========================================================================
    if COLOR_DISPLAY_TYPE:
        valid_types = ('radio', 'pills', 'select', 'color', 'multi')
        if COLOR_DISPLAY_TYPE not in valid_types:
            abort(f"COLOR_DISPLAY_TYPE inválido: {COLOR_DISPLAY_TYPE!r}. Válidos: {valid_types}")
        if attr_color.display_type != COLOR_DISPLAY_TYPE:
            old_dt = attr_color.display_type
            attr_color.write({'display_type': COLOR_DISPLAY_TYPE})
            print(f"\n[*] Cambiado display_type de '{attr_color.name}': '{old_dt}' -> '{COLOR_DISPLAY_TYPE}'")

    # =========================================================================
    # 6. VERIFICACIÓN INTEGRAL DENTRO DE LA TRANSACCIÓN
    # =========================================================================
    sub('5. Verificación Post-Fix (dentro de la transacción)')
    env.flush_all()
    remaining_vals = AttrValue.search([('attribute_id', '=', attr_color.id)], order='name')
    remaining_atypical = remaining_vals.filtered(lambda v: not re.fullmatch(r'[A-Za-z0-9]{2}', (v.name or '').strip()))

    cr.execute("""
        SELECT count(*)
        FROM product_pricelist_item ppi
        JOIN product_product pp ON pp.id = ppi.product_id
        WHERE ppi.applied_on = '0_product_variant'
          AND pp.active = TRUE
          AND (ppi.product_tmpl_id IS NULL OR ppi.product_tmpl_id != pp.product_tmpl_id);
    """)
    misaligned_pl = cr.fetchone()[0]

    cr.execute("SELECT count(*) FROM product_product WHERE barcode LIKE '%%__TMP_FIX';")
    leftover_tmp_barcodes = cr.fetchone()[0]

    print(f"  * Total valores en atributo '{attr_color.name}': {len(remaining_vals)} (display_type={attr_color.display_type})")
    print(f"  * Valores atípicos restantes: {len(remaining_atypical)} {[v.name for v in remaining_atypical]}")
    print(f"  * Reglas product.pricelist.item desalineadas: {misaligned_pl}")
    print(f"  * Barcodes temporales __TMP_FIX residuales: {leftover_tmp_barcodes}")
    print(f"  * Precios: inicial={initial_pl_count} | remapeados={stats['pl_remapped']} | dups eliminados={stats['pl_deduped_removed']}")
    print(f"  * SVL (stock_valuation_layer): inicial={initial_svl_count} | remapeadas={stats['svl_remapped']}")

    if remaining_atypical or misaligned_pl > 0 or leftover_tmp_barcodes > 0 or stats['svl_remapped'] != initial_svl_count:
        abort("Fallo en verificación post-fix.")

    # Muestra rápida de verificación de precios en 3 variantes nuevas SH
    if created_sh_tmpls:
        print("\nMuestra de variantes SH consolidadas (verificando SKU y reglas de precios):")
        sample_sh = created_sh_tmpls[:3].mapped('product_variant_ids').filtered(lambda v: v.active)[:5]
        for sv in sample_sh:
            r_cnt = PricelistItem.search_count([('product_id', '=', sv.id)])
            attrs = sv.product_template_attribute_value_ids.mapped('name')
            print(f"  [{sv.default_code}] {sv.product_tmpl_id.name} | attrs={attrs} | barcode={sv.barcode} | reglas_precio={r_cnt}")

    sub('RESUMEN FINAL')
    for k, v in stats.items():
        print(f"  - {k}: {v}")

    if DRY_RUN:
        cr.execute("ROLLBACK TO SAVEPOINT fix_colores_atipicos_sp")
        print("\n[✓] DRY-RUN COMPLETADO SIN ERRORES: ROLLBACK EJECUTADO (BD sin cambios).")
        print("    Para aplicar en producción:")
        print("    echo \"exec(open('$HOME/tmp/crear_variantes_productos/fix_colores_atipicos.py').read())\" | DRY_RUN=0 odoo-bin shell --no-http --log-level=warn")
    else:
        cr.execute("RELEASE SAVEPOINT fix_colores_atipicos_sp")
        env.cr.commit()
        print("\n[✓] ¡CAMBIOS CONFIRMADOS CON COMMIT EN PRODUCCIÓN!")


if 'env' in globals():
    run_fix(env)
__EOF_FIX_COLOR__
echo "Listo: ~/tmp/crear_variantes_productos/fix_colores_atipicos.py"
echo "Simular (DRY_RUN=1):"
echo "  echo \"exec(open('$HOME/tmp/crear_variantes_productos/fix_colores_atipicos.py').read())\" | DRY_RUN=1 odoo-bin shell --no-http --log-level=warn"

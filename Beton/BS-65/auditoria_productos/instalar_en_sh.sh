#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/auditoria_productos
mkdir -p ~/tmp/auditoria_productos/scripts && cd ~/tmp/auditoria_productos
cat > ~/tmp/auditoria_productos/run_all.sh <<'__EOF_AUDIT__'
#!/bin/bash
# Ejecuta todos los scripts scripts/[0-9]*.py con odoo-bin shell y genera un zip con los .txt resultantes.
# Uso:  bash ~/tmp/auditoria_productos/run_all.sh
#       DB=nombre_base bash ~/tmp/auditoria_productos/run_all.sh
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

# Zip con python (no depende del binario zip)
python3 -c "import shutil,sys; print(shutil.make_archive(sys.argv[1], 'zip', sys.argv[2], sys.argv[3]))" \
  "$BASE/${TASK}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos:"; ls -la "$OUT"
echo "Con errores:"; grep -l "Traceback\|!! ERROR" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${TS}.zip  (descargar desde pestaña Editor)"
__EOF_AUDIT__
cat > ~/tmp/auditoria_productos/scripts/_lib.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Helpers comunes. Se ejecuta dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
import html
import json
import os
import re
import traceback

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA
# ---------------------------------------------------------------------------
ONLY_ACTIVE = True   # Según definición: los productos archivados se obvian


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def has_field(model, fname):
    return fname in env[model]._fields


def safe(fn, *args, **kwargs):
    """Ejecuta fn y, si falla, imprime el traceback y devuelve None (el script sigue)."""
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None
__EOF_AUDIT__
cat > ~/tmp/auditoria_productos/scripts/01_resumen_general.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
from collections import Counter

h('01 - RESUMEN GENERAL DE PRODUCTOS Y ENTORNO (SOLO LECTURA)')

# 1. Compañías
sub('Compañías')
companies = env['res.company'].search([], order='id')
for c in companies:
    print('  id=%s | name=%r | currency=%s | country=%s' % (
        c.id, c.name, c.currency_id.name, c.country_id.code or '-'
    ))

# 2. Módulos relevantes
sub('Módulos relevantes instalados')
mod_names = ['product', 'stock', 'purchase', 'sale_management', 'mrp', 'uom', 'product_expiry', 'account']
mods = env['ir.module.module'].search([('name', 'in', mod_names)], order='name')
for m in mods:
    print('  %-20s state=%-12s version=%s' % (m.name, m.state, m.latest_version or '-'))

# 3. Conteos de product.template
sub('Conteos product.template')
PT = env['product.template']
n_act = PT.search_count([('active', '=', True)])
n_arch = PT.with_context(active_test=False).search_count([('active', '=', False)])
print('  Activos   : %s' % n_act)
print('  Archivados: %s (se obvian en el cruce)' % n_arch)

activos = PT.search([('active', '=', True)])
con_code = activos.filtered(lambda p: (p.default_code or '').strip())
sin_code = activos - con_code
print('  Activos CON default_code: %s' % len(con_code))
print('  Activos SIN default_code: %s' % len(sin_code))

# 4. Duplicados de default_code en activos
sub('default_code duplicados (exacto y strip/upper)')
cnt_exact = Counter((p.default_code or '') for p in con_code)
dup_exact = {k: v for k, v in cnt_exact.items() if v > 1}
print('  Duplicados exactos: %s' % len(dup_exact))
for k, v in sorted(dup_exact.items())[:50]:
    prods = con_code.filtered(lambda p: (p.default_code or '') == k)
    print('    %r (%sx): %s' % (k, v, [(p.id, p.name) for p in prods]))

cnt_norm = Counter((p.default_code or '').strip().upper() for p in con_code)
dup_norm = {k: v for k, v in cnt_norm.items() if v > 1}
print('  Duplicados normalizados (strip+upper): %s' % len(dup_norm))
for k, v in sorted(dup_norm.items())[:50]:
    if k not in dup_exact:
        prods = con_code.filtered(lambda p: (p.default_code or '').strip().upper() == k)
        print('    %r (%sx): %s' % (k, v, [(p.id, p.default_code, p.name) for p in prods]))

# 5. Compañía en productos activos
sub('Distribución por company_id (activos)')
cnt_comp = Counter(p.company_id.name if p.company_id else '<COMPARTIDO / False>' for p in activos)
for k, v in cnt_comp.most_common():
    print('  %-40s %s' % (k, v))

# 6. Tipos, almacenables, variantes, tracking, expiración
sub('Distribuciones clave (activos)')
for fname in ['type', 'is_storable', 'tracking', 'use_expiration_date', 'sale_ok', 'purchase_ok']:
    if has_field('product.template', fname):
        cnt = Counter(getattr(p, fname) for p in activos)
        print('  %-22s %s' % (fname, dict(cnt.most_common())))
    else:
        print('  %-22s <no existe en este Odoo>' % fname)

# 7. Variantes
PP = env['product.product']
n_pp_act = PP.search_count([('active', '=', True)])
multi_var = activos.filtered(lambda p: len(p.product_variant_ids) > 1)
print('  Variantes activas (product.product): %s' % n_pp_act)
print('  Templates con >1 variante          : %s' % len(multi_var))
for p in multi_var[:20]:
    print('    tmpl_id=%s | code=%r | name=%r | variants=%s' % (
        p.id, p.default_code, p.name, len(p.product_variant_ids)
    ))
__EOF_AUDIT__
cat > ~/tmp/auditoria_productos/scripts/02_categorias_y_etiquetas.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
from collections import Counter

h('02 - CATEGORÍAS Y ETIQUETAS DE PRODUCTO (SOLO LECTURA)')

PT = env['product.template']
activos = PT.search([('active', '=', True)])

sub('product.category (todas)')
cnt_cat = Counter(p.categ_id.id for p in activos)
cats = env['product.category'].search([], order='complete_name')
print('Total categorías: %s' % len(cats))
for c in cats:
    print('  id=%4s | activos=%4s | parent_id=%-5s | %s' % (
        c.id, cnt_cat.get(c.id, 0), c.parent_id.id if c.parent_id else '-', c.complete_name
    ))

sub('product.tag (todas)')
if has_field('product.template', 'product_tag_ids') and 'product.tag' in env:
    cnt_tag = Counter()
    for p in activos:
        for t in p.product_tag_ids:
            cnt_tag[t.id] += 1
    tags = env['product.tag'].search([], order='name')
    print('Total etiquetas: %s' % len(tags))
    for t in tags:
        print('  id=%4s | activos=%4s | %s' % (t.id, cnt_tag.get(t.id, 0), t.name))
else:
    print('  product.tag / product_tag_ids no disponible en este modelo')
__EOF_AUDIT__
cat > ~/tmp/auditoria_productos/scripts/03_udm.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
from collections import Counter

h('03 - UNIDADES DE MEDIDA (SOLO LECTURA)')

PT = env['product.template']
activos = PT.search([('active', '=', True)])

has_rel = has_field('uom.uom', 'relative_uom_id')
has_cat = has_field('uom.uom', 'category_id')
has_uom_po = has_field('product.template', 'uom_po_id')
has_uom_ids = has_field('product.template', 'uom_ids')

print('Schema uom.uom         : relative_uom_id=%s | category_id=%s' % (has_rel, has_cat))
print('Schema product.template: uom_po_id=%s | uom_ids=%s' % (has_uom_po, has_uom_ids))

cnt_uom = Counter(p.uom_id.id for p in activos if p.uom_id)
cnt_po = Counter(p.uom_po_id.id for p in activos if p.uom_po_id) if has_uom_po else Counter()

sub('uom.uom (activas)')
uoms = env['uom.uom'].search([('active', '=', True)], order='id')
print('Total UdM activas: %s' % len(uoms))
for u in uoms:
    extra = ''
    if has_rel:
        rel_name = u.relative_uom_id.name if u.relative_uom_id else 'BASE'
        rel_fac = getattr(u, 'relative_factor', '-')
        extra += ' | rel=%s (x%s)' % (rel_name, rel_fac)
    if has_cat:
        extra += ' | cat=%s | type=%s | factor=%s' % (
            u.category_id.name if u.category_id else '-',
            getattr(u, 'uom_type', '-'),
            getattr(u, 'factor', '-'),
        )
    if has_field('uom.uom', 'factor'):
        extra += ' | factor=%s' % u.factor
    print('  id=%4s | use_uom=%4s | use_po=%4s | %-28s%s' % (
        u.id, cnt_uom.get(u.id, 0), cnt_po.get(u.id, 0), u.name, extra
    ))

sub('uom.uom (archivadas, solo resumen)')
uoms_arch = env['uom.uom'].with_context(active_test=False).search([('active', '=', False)])
print('Total UdM archivadas: %s' % len(uoms_arch))
__EOF_AUDIT__
cat > ~/tmp/auditoria_productos/scripts/04_export_productos_json.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
import json

h('04 - EXPORT PRODUCTOS ACTIVOS (JSONL CON PREFIJO PROD|)')

PT = env['product.template']
has_storable = has_field('product.template', 'is_storable')
has_uom_po = has_field('product.template', 'uom_po_id')
has_uom_ids = has_field('product.template', 'uom_ids')
has_tags = has_field('product.template', 'product_tag_ids')
has_tracking = has_field('product.template', 'tracking')
has_exp = has_field('product.template', 'use_expiration_date')

activos = PT.search([('active', '=', True)], order='default_code, id')
print('TOTAL_ACTIVOS=%s' % len(activos))

for p in activos:
    rec = {
        'id': p.id,
        'default_code': p.default_code or '',
        'name': p.name or '',
        'type': p.type if has_field('product.template', 'type') else '',
        'is_storable': bool(p.is_storable) if has_storable else None,
        'categ': p.categ_id.complete_name if p.categ_id else '',
        'categ_id': p.categ_id.id if p.categ_id else None,
        'uom': p.uom_id.name if p.uom_id else '',
        'uom_id': p.uom_id.id if p.uom_id else None,
        'uom_po': p.uom_po_id.name if (has_uom_po and p.uom_po_id) else '',
        'uom_ids': p.uom_ids.mapped('name') if has_uom_ids else [],
        'tags': p.product_tag_ids.mapped('name') if has_tags else [],
        'company_id': p.company_id.id if p.company_id else None,
        'sale_ok': bool(p.sale_ok),
        'purchase_ok': bool(p.purchase_ok),
        'tracking': p.tracking if has_tracking else '',
        'use_expiration_date': bool(p.use_expiration_date) if has_exp else None,
        'barcode': p.barcode or '',
        'variant_count': len(p.product_variant_ids),
    }
    print('PROD|' + json.dumps(rec, ensure_ascii=False))

print('FIN_EXPORT=%s' % len(activos))
__EOF_AUDIT__
cat > ~/tmp/auditoria_productos/scripts/05_campos_producto.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-

h('05 - ESQUEMA DE CAMPOS RELEVANTES EN product.template (SOLO LECTURA)')

PT = env['product.template']
keywords = ('uom', 'type', 'storable', 'track', 'expir', 'life', 'use_time', 'removal', 'alert', 'tag', 'categ', 'default_code', 'barcode', 'company')

sub('Campos estándar que coinciden con palabras clave')
for fname in sorted(PT._fields):
    if fname.startswith('x_'):
        continue
    if any(k in fname for k in keywords):
        f = PT._fields[fname]
        extra = ''
        if f.type == 'selection':
            try:
                extra = ' sel=%s' % f.selection
            except Exception:
                pass
        elif f.type in ('many2one', 'many2many', 'one2many'):
            extra = ' rel=%s' % f.comodel_name
        print('  %-35s %-12s%s' % (fname, f.type, extra))

sub('Campos custom (x_*) en product.template')
custom = [fn for fn in sorted(PT._fields) if fn.startswith('x_')]
print('Total x_*: %s' % len(custom))
for fn in custom:
    f = PT._fields[fn]
    print('  %-35s %-12s label=%r' % (fn, f.type, f.string))
__EOF_AUDIT__
chmod +x ~/tmp/auditoria_productos/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/auditoria_productos:'; ls -R ~/tmp/auditoria_productos | head -50

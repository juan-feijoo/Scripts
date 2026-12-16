#!/bin/bash
mkdir -p ~/tmp/dim34_listas/scripts
cd ~/tmp/dim34_listas || exit 1

cat << '__EOF_DIM34__' > 'run_all.sh'
#!/bin/bash
# Ejecuta los scripts scripts/[0-9]*.py con odoo-bin shell y genera un zip con los .txt resultantes.
# Uso (dry-run por defecto):
#   bash ~/tmp/dim34_listas/run_all.sh
# Para aplicar cambios reales en 02_crear_listas_precios.py:
#   DRY_RUN=0 bash ~/tmp/dim34_listas/run_all.sh
set -u
BASE="$(cd "$(dirname "$0")" && pwd)"
TASK="$(basename "$BASE")"
TS="$(date +%Y%m%d_%H%M%S)"
NAME="resultados_${TS}"
OUT="$BASE/$NAME"
mkdir -p "$OUT"

export BASE_DIR="$BASE"
export OUT_DIR="$OUT"
export DRY_RUN="${DRY_RUN:-1}"

DB="${DB:-${PGDATABASE:-}}"
DB_ARG=""
if [ -n "$DB" ]; then DB_ARG="-d $DB"; fi

# 00 - Entorno
{
  echo "Fecha: $(date)"
  echo "Host: $(hostname)"
  echo "DB: ${DB:-<odoo.conf>}"
  echo "DRY_RUN: $DRY_RUN"
  echo; echo "### odoo-bin --version"; odoo-bin --version 2>&1
} > "$OUT/00_entorno.txt" 2>&1

# NN - Scripts Python dentro de odoo-bin shell
for f in "$BASE"/scripts/[0-9]*.py; do
  [ -f "$f" ] || continue
  n="$(basename "$f" .py)"
  echo ">> Ejecutando $n (DRY_RUN=$DRY_RUN)..."
  echo "exec(open('$BASE/scripts/_lib.py').read()); exec(open('$f').read())" \
    | odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/$n.txt" 2>&1
done

# Zip con python
python3 -c "import shutil,sys; print(shutil.make_archive(sys.argv[1], 'zip', sys.argv[2], sys.argv[3]))" \
  "$BASE/${TASK}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos:"; ls -la "$OUT"
echo "Con errores:"; grep -l "Traceback\|!! ERROR" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${TS}.zip  (descargar desde pestaña Editor)"
__EOF_DIM34__

cat << '__EOF_DIM34__' > 'scripts/_lib.py'
# -*- coding: utf-8 -*-
# Helpers comunes para DIM-34. Se ejecuta dentro de `odoo-bin shell` (`env` ya existe, superusuario).
import json
import os
import traceback

BASE_DIR = os.environ.get('BASE_DIR') or os.path.dirname(os.path.dirname(os.path.abspath(__file__))) if '__file__' in globals() else os.getcwd()
OUT_DIR = os.environ.get('OUT_DIR') or BASE_DIR
DRY_RUN = os.environ.get('DRY_RUN', '1') != '0'

PROVIDER_LABELS = {
    'Abbott': 'Abbott',
    'Britania': 'Britania',
    'Iraola': 'Iraola',
    'Medicatec': 'Medicatec',
    'SistemasAnaliticos': 'Sistemas Analiticos',
    'Tublood': 'Tublood',
    'VanRossum': 'VanRossum',
    'Wiener': 'Wiener',
}


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def has_field(model, fname):
    return fname in env[model]._fields


def safe(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None


def load_listas_data():
    path = os.path.join(BASE_DIR, 'listas_data.json')
    if not os.path.exists(path):
        raise FileNotFoundError('No se encontró %s' % path)
    with open(path, 'r', encoding='utf-8') as f:
        return json.load(f)


def pricelist_name_provider(sheet_name, currency_name):
    label = PROVIDER_LABELS.get(sheet_name, sheet_name)
    return 'Lista Proveedor - %s (%s)' % (label, currency_name)


def pricelist_name_unified(currency_name):
    return 'Lista Unificada %s' % currency_name
__EOF_DIM34__

cat << '__EOF_DIM34__' > 'scripts/01_auditoria_previa.py'
# -*- coding: utf-8 -*-
# 01_auditoria_previa.py - Solo lectura. Audita monedas, listas existentes, match de default_code y categorías.
from collections import defaultdict

h('01 - AUDITORIA PREVIA DIM-34 (SOLO LECTURA)')

data = load_listas_data()
providers = data['providers']

sub('Version Odoo y Compañías')
print('Odoo release:', getattr(env, 'cr', None) and env['ir.module.module'].sudo().search([('name', '=', 'base')], limit=1).latest_version)
for comp in env['res.company'].search([]):
    print('  Company id=%s | %s | currency=%s' % (comp.id, comp.name, comp.currency_id.name))

sub('Monedas ARS y USD')
for cname in ('ARS', 'USD'):
    cur = env['res.currency'].with_context(active_test=False).search([('name', '=', cname)], limit=1)
    if cur:
        print('  %s: id=%s | active=%s | symbol=%s' % (cname, cur.id, cur.active, cur.symbol))
    else:
        print('  !! %s: NO ENCONTRADA' % cname)

sub('Listas de precios existentes (product.pricelist)')
pls = env['product.pricelist'].with_context(active_test=False).search([], order='id')
for pl in pls:
    cnt = env['product.pricelist.item'].search_count([('pricelist_id', '=', pl.id)])
    print('  id=%-4s | active=%-5s | %-4s | company=%-20s | items=%-5s | %s' % (
        pl.id, pl.active, pl.currency_id.name, pl.company_id.name or 'Global', cnt, pl.name
    ))

sub('Match de default_code contra product.product y auditoria de categorias')
all_skus = set()
for p in providers:
    for it in p['items']:
        all_skus.add(it['sku'])

products = env['product.product'].with_context(active_test=False).search([('default_code', 'in', list(all_skus))])
by_code = defaultdict(list)
for prod in products:
    by_code[prod.default_code].append(prod)

dup_in_odoo = {k: v for k, v in by_code.items() if len(v) > 1}
print('SKUs unicos en Excel: %s | Encontrados en Odoo (default_code exacto): %s | Duplicados en Odoo: %s' % (
    len(all_skus), len(by_code), len(dup_in_odoo)
))
if dup_in_odoo:
    print('  !! Ejemplos de default_code duplicados en Odoo (primeros 15):')
    for k, prods in list(dup_in_odoo.items())[:15]:
        print('     %s -> ids=%s' % (k, [(pr.id, pr.active, pr.display_name) for pr in prods]))

for p in providers:
    sheet = p['sheet']
    skus = {it['sku'] for it in p['items']}
    found_active = 0
    found_archived = 0
    missing = 0
    categs = defaultdict(int)
    for sku in skus:
        prods = by_code.get(sku, [])
        if not prods:
            missing += 1
        else:
            act = [pr for pr in prods if pr.active]
            if act:
                found_active += 1
                categs[act[0].categ_id.complete_name] += 1
            else:
                found_archived += 1
    top_cats = sorted(categs.items(), key=lambda x: -x[1])[:5]
    print('\n  [%s] (%s, recargo %.0f%%)' % (sheet, p['currency'], p['margin'] * 100))
    print('    SKUs unicos=%s | activos=%s | archivados=%s | no encontrados=%s' % (
        len(skus), found_active, found_archived, missing
    ))
    print('    Categorias distintas=%s | Top 5: %s' % (len(categs), top_cats))

env.cr.rollback()
__EOF_DIM34__

cat << '__EOF_DIM34__' > 'scripts/02_crear_listas_precios.py'
# -*- coding: utf-8 -*-
# 02_crear_listas_precios.py - Crea/actualiza 8 listas de proveedor y 2 listas unificadas (ARS/USD).
# Por defecto corre en DRY_RUN=True (hace rollback al final). Para aplicar cambios: DRY_RUN=0
import os
from collections import defaultdict

h('02 - CREACION DE LISTAS DE PRECIOS POR PROVEEDOR Y UNIFICADAS (DRY_RUN=%s)' % DRY_RUN)

DUP_POLICY = 'last'        # 'last' | 'max' | 'first'
INCLUDE_ARCHIVED = False   # True para incluir product.product con active=False
UNIFIED_USD_IN_ARS = True  # True: 'Lista Unificada USD' usa moneda ARS (convierte USD->ARS al vender)

data = load_listas_data()
providers = data['providers']

# 1. Validar monedas ARS y USD
currencies = {}
for cname in ('ARS', 'USD'):
    cur = env['res.currency'].with_context(active_test=False).search([('name', '=', cname)], limit=1)
    if not cur:
        raise ValueError('No se encontró la moneda %s en Odoo.' % cname)
    if not cur.active:
        print('  !! ADVERTENCIA: La moneda %s está inactiva (active=False).' % cname)
    currencies[cname] = cur

# 2. Indexar product.product por default_code
all_skus = {it['sku'] for p in providers for it in p['items']}
products = env['product.product'].with_context(active_test=False).search([('default_code', 'in', list(all_skus))])
by_code = defaultdict(list)
for prod in products:
    by_code[prod.default_code].append(prod)


def pick_product(sku):
    prods = by_code.get(sku, [])
    if not prods:
        return None, 'missing'
    active_prods = [pr for pr in prods if pr.active]
    if active_prods:
        return active_prods[0], ('dup_odoo' if len(active_prods) > 1 else 'ok')
    if INCLUDE_ARCHIVED:
        return prods[0], 'archived_included'
    return None, 'archived'


def get_or_create_pricelist(name, currency):
    pl = env['product.pricelist'].with_context(active_test=False).search([('name', '=', name)], limit=1)
    if pl:
        vals = {'currency_id': currency.id, 'active': True}
        if pl.company_id:
            vals['company_id'] = False
        pl.write(vals)
        # Limpiar reglas previas para reemplazo idempotente
        pl.item_ids.unlink()
        return pl, 'updated'
    vals = {
        'name': name,
        'currency_id': currency.id,
        'company_id': False,
        'active': True,
    }
    pl = env['product.pricelist'].create(vals)
    return pl, 'created'


report_lines = []
missing_lines = []
provider_pricelists = {}   # sheet -> pricelist
unified_candidates = {'ARS': defaultdict(list), 'USD': defaultdict(list)}  # currency -> prod_id -> [(seq, sheet, pl, margin, sku, price)]
sample_checks = []

seq_counter = 10
for p in providers:
    sheet = p['sheet']
    cur_name = p['currency']
    margin = p['margin']
    currency = currencies[cur_name]
    pl_name = pricelist_name_provider(sheet, cur_name)
    pl, action = get_or_create_pricelist(pl_name, currency)
    provider_pricelists[sheet] = pl

    # Agrupar duplicados internos del Excel
    grouped = defaultdict(list)
    no_price = []
    for it in p['items']:
        if it['price'] is None:
            no_price.append(it)
        else:
            grouped[it['sku']].append(it)

    internal_dups_diff = []
    chosen_items = {}
    for sku, rows in grouped.items():
        if len(rows) > 1:
            prices = [r['price'] for r in rows]
            if len(set(prices)) > 1:
                internal_dups_diff.append((sku, [(r['row'], r['price']) for r in rows]))
        if DUP_POLICY == 'max':
            chosen_items[sku] = max(rows, key=lambda r: r['price'])
        elif DUP_POLICY == 'first':
            chosen_items[sku] = rows[0]
        else:
            chosen_items[sku] = rows[-1]

    item_vals_list = []
    matched_count = 0
    missing_skus = []
    archived_skus = []
    dup_odoo_skus = []

    for sku, it in chosen_items.items():
        prod, status = pick_product(sku)
        if status == 'missing':
            missing_skus.append((it['row'], sku, it['price']))
            continue
        if status == 'archived':
            archived_skus.append((it['row'], sku, it['price']))
            continue
        if status == 'dup_odoo':
            dup_odoo_skus.append(sku)

        matched_count += 1
        item_vals_list.append({
            'pricelist_id': pl.id,
            'applied_on': '0_product_variant',
            'product_id': prod.id,
            'compute_price': 'fixed',
            'fixed_price': it['price'],
            'min_quantity': 0,
        })
        unified_candidates[cur_name][prod.id].append((seq_counter, sheet, pl, margin, sku, it['price'], prod))

    if item_vals_list:
        env['product.pricelist.item'].create(item_vals_list)

    if matched_count > 0:
        # Guardar 1 muestra para verificar calculo en Odoo 18
        first_vals = item_vals_list[0]
        sample_prod = env['product.product'].browse(first_vals['product_id'])
        sample_checks.append((sheet, cur_name, pl, margin, sample_prod, first_vals['fixed_price']))

    summary = (
        '[%s] (%s | recargo %.0f%%) -> %s (%s, id=%s): '
        'items_creados=%s | sin_precio=%s | dups_excel_distintos=%s | no_encontrados=%s | archivados=%s | dups_odoo=%s'
    ) % (
        sheet, cur_name, margin * 100, pl_name, action, pl.id,
        matched_count, len(no_price), len(internal_dups_diff),
        len(missing_skus), len(archived_skus), len(dup_odoo_skus)
    )
    print(summary)
    report_lines.append(summary)

    if missing_skus or archived_skus or no_price or internal_dups_diff:
        missing_lines.append('\n' + '=' * 80)
        missing_lines.append('PROVEEDOR: %s (%s) - %s' % (sheet, p['cuit'], p['razon_social']))
        missing_lines.append('=' * 80)
        if missing_skus:
            missing_lines.append('-- Productos NO encontrados en Odoo (default_code): %s' % len(missing_skus))
            for rnum, sku, price in missing_skus:
                missing_lines.append('  Fila %-5s | SKU: %-25s | Precio: %s' % (rnum, sku, price))
        if archived_skus:
            missing_lines.append('-- Productos archivados en Odoo (active=False): %s' % len(archived_skus))
            for rnum, sku, price in archived_skus:
                missing_lines.append('  Fila %-5s | SKU: %-25s | Precio: %s' % (rnum, sku, price))
        if no_price:
            missing_lines.append('-- Filas sin precio en Excel: %s' % len(no_price))
            for it in no_price:
                missing_lines.append('  Fila %-5s | SKU: %-25s' % (it['row'], it['sku']))
        if internal_dups_diff:
            missing_lines.append('-- Duplicados internos con precio distinto (se tomo %s): %s' % (DUP_POLICY, len(internal_dups_diff)))
            for sku, pairs in internal_dups_diff:
                missing_lines.append('  SKU: %-25s | ocurrencias=%s' % (sku, pairs))

    seq_counter += 10

# 3. Crear listas unificadas ARS, USD y ARS + USD
sub('Creacion de Listas Unificadas')
overlaps_log = []
for cur_name in ('ARS', 'USD'):
    uni_name = pricelist_name_unified(cur_name)
    uni_currency = currencies['ARS'] if (cur_name == 'USD' and UNIFIED_USD_IN_ARS) else currencies[cur_name]
    uni_pl, action = get_or_create_pricelist(uni_name, uni_currency)
    uni_items = []
    for prod_id, entries in unified_candidates[cur_name].items():
        if len(entries) > 1:
            overlaps_log.append((cur_name, entries[0][4], [(e[1], e[5], e[3]) for e in entries]))
        # Si hay solapamiento, tomamos la primera ocurrencia segun el orden de pestañas
        _, sheet, prov_pl, margin, sku, price, prod = entries[0]
        uni_items.append({
            'pricelist_id': uni_pl.id,
            'applied_on': '0_product_variant',
            'product_id': prod_id,
            'compute_price': 'formula',
            'base': 'pricelist',
            'base_pricelist_id': prov_pl.id,
            'price_discount': round(-margin * 100.0, 4),
            'min_quantity': 0,
        })
    if uni_items:
        env['product.pricelist.item'].create(uni_items)
    msg = '[%s] %s (moneda=%s, id=%s): %s reglas creadas' % (
        action.upper(), uni_name, uni_currency.name, uni_pl.id, len(uni_items)
    )
    print(msg)
    report_lines.append(msg)

# 3b. Lista Unificada ARS + USD (en ARS, con reglas por variante de todos los proveedores)
all_uni_name = 'Lista Unificada ARS + USD'
all_uni_pl, all_action = get_or_create_pricelist(all_uni_name, currencies['ARS'])
all_uni_items = []
seen_all_prods = set()
for cur_name in ('ARS', 'USD'):
    for prod_id, entries in unified_candidates[cur_name].items():
        if prod_id in seen_all_prods:
            continue
        seen_all_prods.add(prod_id)
        _, sheet, prov_pl, margin, sku, price, prod = entries[0]
        all_uni_items.append({
            'pricelist_id': all_uni_pl.id,
            'applied_on': '0_product_variant',
            'product_id': prod_id,
            'compute_price': 'formula',
            'base': 'pricelist',
            'base_pricelist_id': prov_pl.id,
            'price_discount': round(-margin * 100.0, 4),
            'min_quantity': 0,
        })
if all_uni_items:
    env['product.pricelist.item'].create(all_uni_items)
msg_all = '[%s] %s (moneda=ARS, id=%s): %s reglas creadas' % (
    all_action.upper(), all_uni_name, all_uni_pl.id, len(all_uni_items)
)
print(msg_all)
report_lines.append(msg_all)

if overlaps_log:
    missing_lines.append('\n' + '=' * 80)
    missing_lines.append('SOLAPAMIENTOS ENTRE PROVEEDORES EN LISTA UNIFICADA: %s' % len(overlaps_log))
    missing_lines.append('(En Odoo aplica la primera regla segun orden de pestañas)')
    missing_lines.append('=' * 80)
    for cur_name, sku, info in overlaps_log:
        missing_lines.append('  [%s] SKU %-20s -> %s' % (cur_name, sku, info))

# 4. Prueba matematica de calculo en Odoo 18
sub('Verificacion de calculo en Listas Unificadas (muestra por proveedor)')
usd_to_ars = currencies['USD']._get_conversion_rate(currencies['USD'], currencies['ARS'], env.company, env.cr.now())
print('  Tipo de cambio Odoo (1 USD -> ARS): %.4f' % usd_to_ars)
uni_pls = {
    'ARS': env['product.pricelist'].search([('name', '=', pricelist_name_unified('ARS'))], limit=1),
    'USD': env['product.pricelist'].search([('name', '=', pricelist_name_unified('USD'))], limit=1),
}
for sheet, cur_name, prov_pl, margin, prod, base_price in sample_checks:
    uni_pl = uni_pls[cur_name]
    got_prov = prov_pl._get_product_price(prod, 1.0)
    got_uni = uni_pl._get_product_price(prod, 1.0)
    got_all = all_uni_pl._get_product_price(prod, 1.0)
    factor = usd_to_ars if cur_name == 'USD' else 1.0
    expected_ars = round(base_price * (1.0 + margin) * factor, 2)
    print('  %-18s | SKU=%-12s | prov(%s)=%.2f | uni(%s)=%.2f | ARS+USD=%.2f | esperado_ARS=%.2f' % (
        sheet, prod.default_code, cur_name, got_prov, uni_pl.currency_id.name, got_uni, got_all, expected_ars
    ))

# 5. Guardar productos_no_encontrados.txt
out_paths = [os.path.join(BASE_DIR, 'productos_no_encontrados.txt')]
if OUT_DIR != BASE_DIR:
    out_paths.append(os.path.join(OUT_DIR, 'productos_no_encontrados.txt'))
for pth in out_paths:
    with open(pth, 'w', encoding='utf-8') as f:
        f.write('\n'.join(report_lines) + '\n')
        f.write('\n'.join(missing_lines) + '\n')
    print('Archivo generado:', pth)

# 6. Commit o Rollback segun DRY_RUN
if DRY_RUN:
    env.cr.rollback()
    print('\n[DRY-RUN] Rollback ejecutado. No se modifico la base de datos.')
else:
    env.cr.commit()
    print('\n[COMMIT] Listas de precios guardadas en la base de datos.')
__EOF_DIM34__

base64 -d << '__EOF_DIM34_B64__' | gunzip > 'listas_data.json'
H4sIAAAAAAAC/7S9X5Ndx3Hl++5PgeCzz+GuzPo7b40GIMEEiDa6aUl2OBw0B2MjRiInSGom7In73W/uBkVyYupXqrydV2E5GACV6+ysWlVZmauy/vffPHv2
2f/4/rv/+fG/fvj+h8/+y7N/sj949ux/P/5/+6sf/v3Dhx/tjz+7+dd//e7HHz/727/8xfdf/+d33/7LD9998/HrPz7+/fPn7x4enr25ef7u/c3Du/evX94/
u3n/m5dfPrz+8ubZ/c0v/8tv/vzx0aIel3IcPVf7h/Trv/7++w/ffvMfj0bf3//yF3/6+vt/+/it/fFxPX7+w48/fvjTLz/71z/906/87n/ZX8rf/vrPfvjv
fz5ttxfPROz/Pvs//vJ/fP/xmw/216op9Wv++a/+n79dASgDZJ0D9HocV0mbAJkA9FmGL6jS9bimsYlQFgjwCdI0tXxtZROiEkTGj+hHK/kqsonQFgj0EUc7
qlzT7kh0gmjPcoK5dORcylU3EQYhdHZTHbVej76JkI4FhBIhcu75OnaHIqU5hgz6iFxHStuUS4L2caR12EjX7S+Ysvr1/YMtWzTSVUbZn0tpSuuHV+8u9QAn
lWOkcU3b3zCldS611j6O1OYgSWu1CZu3v2PK7ENefZGO25dzjKHJBmO0XYiGEI0gektFrroNMaX2oQZRCSLb4nFc+/aknXL7yKejYCgO450N+C61ZUrto7z6
ogKCFjFe1137U1of9dUXWshJSVoWubbtb5hS++ivvijkJZFe9bq7EcmU2SkthqEccq4d25+QCSEX/ARbGa9pd7ZKQYQK61+vvZar7EYEUgmBhkGOPA699u1x
mJI6GR0EELrFNPmadrdSmVI6DRto2CTG0DEcozAIQGGLEK1Hk2veHQWdEjof9gmwRaRe5bDYdXeu6pTSeTAbupbhmEg653O6e0nDrKMlLfsBjSohaBRCJoQc
hVDmO9zdSxoG0aK5X2UbYUrovFr2xNZu+4ZdgIYAKQZgyucq/AWtj1yvursi6SAA4nMzrlnUuguQp3QWi8Xk7UFhZaqpHdtOyom+oZB9O57ovv155J0O+w9M
1PwYT+4uqnnK5l6EAcxBdk48to/TUzbf5DIkWVxM+1vRXpvj0F4I5RgjDqUSisWOcSiNUQI91hElSRzKYJS4cSkHokiJQ0mIUjKj1Gbn+euxnRwSRKmJUcY5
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
7zR+/G//+Bd//F//+Bf/7/8DTC6EEuX5BwA=
__EOF_DIM34_B64__

chmod +x run_all.sh
md5sum run_all.sh listas_data.json scripts/*.py

#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/KP-24
mkdir -p ~/tmp/KP-24/scripts && cd ~/tmp/KP-24
cat > ~/tmp/KP-24/run_all.sh <<'__EOF_AUDIT__'
#!/bin/bash
# Ejecuta todos los scripts scripts/[0-9]*.py con odoo-bin shell y genera un zip con los .txt resultantes.
# Uso:  DRY_RUN=1 bash ~/tmp/KP-24/run_all.sh   (Simulación por defecto: ROLLBACK)
#       DRY_RUN=0 bash ~/tmp/KP-24/run_all.sh   (Ejecución persistente: COMMIT)
#       DB=otra_base DRY_RUN=1 bash ~/tmp/KP-24/run_all.sh
set -u
BASE="$(cd "$(dirname "$0")" && pwd)"
TASK="$(basename "$BASE")"
TS="$(date +%Y%m%d_%H%M%S)"
MODE_TAG="dryrun"
if [ "${DRY_RUN:-1}" = "0" ] || [ "${DRY_RUN:-1}" = "false" ] || [ "${DRY_RUN:-1}" = "no" ]; then
  MODE_TAG="commit"
fi
NAME="resultados_${MODE_TAG}_${TS}"
OUT="$BASE/$NAME"
mkdir -p "$OUT"

DB="${DB:-${PGDATABASE:-}}"
DB_ARG=""
if [ -n "$DB" ]; then DB_ARG="-d $DB"; fi

echo "======================================================================"
echo " KP-24 | Modo DRY_RUN=${DRY_RUN:-1} (${MODE_TAG}) | Base: ${DB:-<odoo.conf>}"
echo "======================================================================"

# 00 - Entorno
{
  echo "Fecha: $(date)"
  echo "Host: $(hostname)"
  echo "DB: ${DB:-<odoo.conf>}"
  echo "DRY_RUN: ${DRY_RUN:-1}"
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
  echo ">> Ejecutando $n (DRY_RUN=${DRY_RUN:-1}) ..."
  echo "exec(open('$BASE/scripts/_lib.py').read()); exec(open('$f').read())" \
    | DRY_RUN="${DRY_RUN:-1}" FORCE_MIGRATE="${FORCE_MIGRATE:-0}" odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/$n.txt" 2>&1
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
  "$BASE/${TASK}_${MODE_TAG}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos en $OUT:"
ls -la "$OUT"
echo "Con errores:"
grep -l "Traceback\|!! ERROR\|\[ERROR CRÍTICO\]" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${MODE_TAG}_${TS}.zip  (descargar desde pestaña Editor)"
__EOF_AUDIT__
cat > ~/tmp/KP-24/scripts/_lib.py <<'__EOF_AUDIT__'
# Helpers comunes para KP-24 (Odoo 17/18/19 Enterprise - Odoo.sh).
# Se ejecuta dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
import base64
import gc
import gzip
import html
import inspect
import json
import os
import re
import traceback

COMPANY_NAME = os.environ.get('COMPANY_NAME', '')

# Nombres objetivo acordados para KP-24
NAME_POR_UNIDAD = 'Por Unidad (ARS)'
NAME_POR_BULTO = 'Por Bulto (ARS)'
NAME_POR_VOLUMEN = 'Por Volumen (ARS)'

# Payload comprimido de los 969 productos con desglose == 1 (de KP-13):
# { default_code: [costo_bulto, uni_bulto, costo_unitario, margen_publico, margen_mayorista, margen_desglose] }
DESGLOSE_PAYLOAD_B64 = '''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'''

_DESGLOSE_CACHE = None


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def get_dry_run():
    val = os.environ.get('DRY_RUN', '1').strip().lower()
    return val not in ('0', 'false', 'no')


def limpiar_memoria(env):
    try:
        env.flush_all()
    except Exception:
        pass
    try:
        env.invalidate_all()
    except Exception:
        try:
            env.cache.clear()
        except Exception:
            pass
    gc.collect()


def get_desglose_payload():
    global _DESGLOSE_CACHE
    if _DESGLOSE_CACHE is None:
        raw = gzip.decompress(base64.b64decode(DESGLOSE_PAYLOAD_B64)).decode('utf-8')
        _DESGLOSE_CACHE = json.loads(raw)
    return _DESGLOSE_CACHE


def get_active_langs(env):
    return env['res.lang'].search([('active', '=', True)])


def set_pricelist_name_all_langs(env, pricelist, new_name):
    langs = get_active_langs(env)
    if not langs:
        pricelist.write({'name': new_name})
        return
    for lang in langs:
        pricelist.with_context(lang=lang.code).write({'name': new_name})


def get_all_translated_names(env, rec):
    langs = get_active_langs(env)
    names = set()
    if rec.name:
        names.add(rec.name.strip().lower())
    for lang in langs:
        val = rec.with_context(lang=lang.code).name
        if val:
            names.add(val.strip().lower())
    return names


def resolve_kiddie_pricelists(env):
    """Clasifica las listas de precios de Kiddie sin colisiones de subcadenas
    (por ejemplo evitando confundir 'Desglose - Venta por Unidad (ARS)' con 'Por Unidad (ARS)').
    """
    Pricelist = env['product.pricelist'].with_context(active_test=False)
    all_pls = Pricelist.search([], order='id asc')

    res = {
        'all': all_pls,
        'publico_old': None,
        'mayorista_old': None,
        'desglose': None,
        'por_unidad': None,
        'por_bulto': None,
        'por_volumen': None,
        '30_dias': None,
        'licitacion': None,
        'lista_5': None,
        'lista_6': None,
        'dolares': None,
    }

    exact_unidad = {'por unidad (ars)', 'por unidad', 'x unidad', 'x unidad (ars)'}
    exact_bulto = {'por bulto (ars)', 'por bulto', 'x bulto', 'x bulto (ars)'}
    exact_volumen = {'por volumen (ars)', 'por volumen', 'x volumen', 'x volumen (ars)'}
    exact_publico = {
        'público (ars)', 'publico (ars)', 'público', 'publico',
        'public pricelist', 'lista de precios pública',
        'lista predeterminada - minorista 1 (ars)',
    }
    exact_mayorista = {'mayorista (ars)', 'mayorista'}

    for pl in all_pls:
        names = get_all_translated_names(env, pl)
        has_desglose = any('desglose' in n for n in names)

        if has_desglose and not res['desglose']:
            res['desglose'] = pl
            continue

        if (names & exact_unidad) and not res['por_unidad']:
            res['por_unidad'] = pl
            continue

        if (names & exact_bulto) and not res['por_bulto']:
            res['por_bulto'] = pl
            continue

        if (names & exact_volumen) and not res['por_volumen']:
            res['por_volumen'] = pl
            continue

        if (names & exact_publico) and not res['publico_old']:
            res['publico_old'] = pl
            continue

        if (names & exact_mayorista) and not res['mayorista_old']:
            res['mayorista_old'] = pl
            continue

        if any('30 días' in n or '30 dias' in n for n in names) and not res['30_dias']:
            res['30_dias'] = pl
            continue

        if any('licitación' in n or 'licitacion' in n for n in names) and not res['licitacion']:
            res['licitacion'] = pl
            continue

        if any('lista 5' in n for n in names) and not res['lista_5']:
            res['lista_5'] = pl
            continue

        if any('lista 6' in n for n in names) and not res['lista_6']:
            res['lista_6'] = pl
            continue

        if (pl.currency_id.name == 'USD' or any('dólares' in n or 'dolares' in n for n in names)) and not res['dolares']:
            res['dolares'] = pl
            continue

    return res


def find_partners_with_pricelist(env, pricelist_id):
    """Busca contactos que tengan asignada explícitamente una lista de precios.
    En Odoo 19, res.partner.property_product_pricelist es no almacenado (store=False)
    y el valor específico por contacto vive en specific_property_product_pricelist.
    """
    Partner = env['res.partner']
    candidate_fields = []
    for fname in ('specific_property_product_pricelist', 'property_product_pricelist'):
        if fname in Partner._fields:
            fobj = Partner._fields[fname]
            if getattr(fobj, 'store', False) or getattr(fobj, 'search', None):
                candidate_fields.append(fname)
    for fname, fobj in Partner._fields.items():
        if fname not in candidate_fields and getattr(fobj, 'comodel_name', None) == 'product.pricelist':
            if getattr(fobj, 'store', False) or getattr(fobj, 'search', None):
                candidate_fields.append(fname)

    for fname in candidate_fields:
        try:
            with env.cr.savepoint():
                return Partner.search([(fname, '=', pricelist_id)])
        except Exception:
            continue

    all_partners = Partner.search([])
    return all_partners.filtered(
        lambda p: p.property_product_pricelist and p.property_product_pricelist.id == pricelist_id
    )


def calc_pricelist_price(pricelist, variant, qty=1.0, uom=None):
    """Evalúa el precio de un producto en una lista compatible con Odoo 17, 18 y 19.
    En Odoo 19 _get_product_price define (product, *args, **kwargs), por lo que se
    verifica tanto 'uom' explícito como **kwargs (VAR_KEYWORD).
    """
    sig = inspect.signature(pricelist._get_product_price)
    has_var_kw = any(p.kind == inspect.Parameter.VAR_KEYWORD for p in sig.parameters.values())
    kwargs = {}
    if uom:
        if 'uom' in sig.parameters or has_var_kw:
            kwargs['uom'] = uom
        elif 'uom_id' in sig.parameters:
            kwargs['uom_id'] = uom.id
    return pricelist._get_product_price(variant, qty, **kwargs)


def has_field(model, fname):
    return fname in env[model]._fields


def safe(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None
__EOF_AUDIT__
cat > ~/tmp/KP-24/scripts/01_diagnostico_listas_actuales.py <<'__EOF_AUDIT__'
"""
================================================================================
01 - DIAGNÓSTICO DE LISTAS DE PRECIOS ACTUALES, DESGLOSE Y PUNTO DE VENTA (KP-24)
================================================================================
Script 100% SOLO LECTURA. Releva:
1. Listas de precios activas e inactivas, orden, cantidad de reglas y clientes asignados.
2. Estado de Punto de Venta (pos.config y sesiones abiertas).
3. Verificación de normalización de costos (KP-13) sobre los 969 productos con desglose.
4. Comparativa ANTES vs PROYECCIÓN KP-24 en productos testigo (CON y SIN desglose).
"""

h('01 - DIAGNÓSTICO DE LISTAS DE PRECIOS, DESGLOSE Y PUNTO DE VENTA (KP-24)')

Pricelist = env['product.pricelist']
PricelistItem = env['product.pricelist.item']
Template = env['product.template']
Partner = env['res.partner']

sub('1. Información del Entorno')
print('  Base de datos : %s' % env.cr.dbname)
print('  Compañía      : %s (ID: %s, Moneda: %s)' % (
    env.company.name, env.company.id, env.company.currency_id.name
))
print('  Idiomas act.  : %s' % get_active_langs(env).mapped('code'))

# -------------------------------------------------------------------------
# 2. RELEVAMIENTO DE TODAS LAS LISTAS DE PRECIOS
# -------------------------------------------------------------------------
sub('2. Relevamiento de Listas de Precios (product.pricelist)')
pls_map = resolve_kiddie_pricelists(env)
all_pls = pls_map['all']

print('  %-4s | %-38s | %-6s | %-8s | %-8s | %-10s' % (
    'ID', 'Nombre (es_AR / actual)', 'Moneda', 'Activa', 'Sec.', 'Reglas'
))
print('  ' + '-' * 88)
for pl in all_pls:
    es_name = pl.with_context(lang='es_AR').name if 'es_AR' in get_active_langs(env).mapped('code') else pl.name
    rule_count = PricelistItem.search_count([('pricelist_id', '=', pl.id)])
    print('  %-4s | %-38s | %-6s | %-8s | %-8s | %-10d' % (
        pl.id, (es_name or pl.name)[:38], pl.currency_id.name,
        'SÍ' if pl.active else 'NO', pl.sequence, rule_count
    ))

print('\n  Clasificación detectada para KP-24:')
for key in ['publico_old', 'mayorista_old', 'desglose', 'por_unidad', 'por_bulto', 'por_volumen',
            '30_dias', 'licitacion', 'lista_5', 'lista_6', 'dolares']:
    rec = pls_map.get(key)
    print('    - %-15s : %s' % (
        key, ('[ID %s] %s (active=%s)' % (rec.id, rec.name, rec.active)) if rec else '<No existe aún>'
    ))

# Clientes que apuntan a Desglose (si existe)
if pls_map['desglose']:
    partners_desg = find_partners_with_pricelist(env, pls_map['desglose'].id)
    print('\n  Contactos con lista Desglose asignada actualmente: %d' % len(partners_desg))

# -------------------------------------------------------------------------
# 3. RELEVAMIENTO DE PUNTO DE VENTA (pos.config)
# -------------------------------------------------------------------------
sub('3. Relevamiento de Punto de Venta (pos.config)')
if 'pos.config' in env:
    PosConfig = env['pos.config']
    configs = PosConfig.search([])
    print('  Puntos de Venta activos encontrados: %d' % len(configs))
    for cfg in configs:
        def_pl = cfg.pricelist_id.name if has_field('pos.config', 'pricelist_id') and cfg.pricelist_id else '<Ninguna>'
        use_pl = cfg.use_pricelist if has_field('pos.config', 'use_pricelist') else 'N/A'
        avail = cfg.available_pricelist_ids.mapped('name') if has_field('pos.config', 'available_pricelist_ids') else []
        open_sess = []
        if 'pos.session' in env:
            open_sess = env['pos.session'].search([
                ('config_id', '=', cfg.id),
                ('state', '!=', 'closed')
            ]).mapped('name')
        print('  * [ID %s] %s' % (cfg.id, cfg.name))
        print('      use_pricelist           : %s' % use_pl)
        print('      pricelist_id (defecto)  : %s' % def_pl)
        print('      available_pricelist_ids : %s' % avail)
        print('      Sesiones abiertas       : %s' % (open_sess if open_sess else 'Ninguna (libre para editar)'))
else:
    print('  [INFO] El módulo point_of_sale no está instalado en esta base.')

# -------------------------------------------------------------------------
# 4. AUDITORÍA DE LOS 969 PRODUCTOS CON DESGLOSE (PRE-REQUISITO KP-13)
# -------------------------------------------------------------------------
sub('4. Auditoría de los 969 Productos con Desglose (KP-13 -> KP-24)')
desglose_data = get_desglose_payload()

prods_db = Template.search_read(
    [('default_code', 'in', list(desglose_data.keys()))],
    ['id', 'default_code', 'name', 'standard_price']
)
prod_by_code = {p['default_code']: p for p in prods_db}

costo_unitario_ok = 0
costo_aun_bulto = 0
costo_otro = 0
margen_menor_pub = []

for code, meta in desglose_data.items():
    costo_bulto, ub, costo_unit, m_pub, m_may, m_des = meta
    if 0 < m_des < m_pub:
        margen_menor_pub.append((code, m_pub, m_may, m_des))
    p = prod_by_code.get(code)
    if not p:
        continue
    curr_cost = p['standard_price']
    if ub > 1:
        if abs(curr_cost - costo_bulto) < 0.05 and abs(costo_bulto - costo_unit) > 0.1:
            costo_aun_bulto += 1
        elif abs(curr_cost - costo_unit) < 0.05:
            costo_unitario_ok += 1
        else:
            costo_otro += 1
    else:
        costo_unitario_ok += 1

print('  Productos con desglose en payload KP-13 : %d' % len(desglose_data))
print('  Productos encontrados en Odoo           : %d' % len(prod_by_code))
print('  - Con costo unitario normalizado (OK)   : %d' % costo_unitario_ok)
print('  - Con costo de bulto sin dividir        : %d' % costo_aun_bulto)
print('  - Con costo modificado posteriormente   : %d' % costo_otro)

if costo_aun_bulto > 50:
    print('\n  [ALERTA] Se detectaron %d productos cuyo standard_price aún almacena el costo de BULTO.' % costo_aun_bulto)
    print('           Ejecutar primero KP-13 (costos_desglose) antes de persistir KP-24.')

if margen_menor_pub:
    print('\n  [NOTA FUNCIONAL] %d productos en el legado tenían 0 < margen_desglose < margen_publico:' % len(margen_menor_pub))
    for c_code, mp, mm, md in margen_menor_pub[:10]:
        print('    - Código %-8s : Público=%.2f%% | Mayorista=%.2f%% | Desglose=%.2f%%' % (c_code, mp, mm, md))

# -------------------------------------------------------------------------
# 5. COMPARATIVA EN PRODUCTOS TESTIGO (CHAMBRIL vs BOLÍGRAFO)
# -------------------------------------------------------------------------
sub('5. Vista Previa de Mapeo KP-24 en Productos Testigo')

pl_pub_src = pls_map['por_unidad'] or pls_map['publico_old']
pl_may_src = pls_map['por_bulto'] or pls_map['mayorista_old']
pl_des_src = pls_map['desglose']

def get_item_margin_str(pl, tmpl_id):
    if not pl:
        return 'N/A'
    it = PricelistItem.search([('pricelist_id', '=', pl.id), ('product_tmpl_id', '=', tmpl_id)], limit=1)
    if not it:
        return '<sin regla>'
    if it.compute_price == 'formula':
        return '%+.2f%%' % (-it.price_discount)
    if it.compute_price == 'fixed':
        return 'Fijo $%.2f' % it.fixed_price
    return '%s' % it.compute_price

# Buscar un bolígrafo real sin desglose como testigo
boligrafo = Template.search([
    ('name', 'ilike', 'BOLIGRAFO'),
    ('default_code', '!=', False),
    ('default_code', 'not in', list(desglose_data.keys())),
], limit=1)

witness_codes = ['2675', '37324', '710', '1051', '38552']
if boligrafo and boligrafo.default_code not in witness_codes:
    witness_codes.insert(3, boligrafo.default_code)

for w_code in witness_codes:
    tmpl = Template.search([('default_code', '=', w_code)], limit=1)
    if not tmpl:
        continue
    es_desg = w_code in desglose_data
    m_pub_str = get_item_margin_str(pl_pub_src, tmpl.id)
    m_may_str = get_item_margin_str(pl_may_src, tmpl.id)
    m_des_str = get_item_margin_str(pl_des_src, tmpl.id) if es_desg else '-'
    print('\n  * [%s] %s (%s)' % (w_code, tmpl.name[:52], 'CON DESGLOSE' if es_desg else 'SIN DESGLOSE'))
    print('      Costo actual (standard_price): $ %.4f | UdM Base: %s' % (tmpl.standard_price, tmpl.uom_id.name))
    print('      Reglas actuales  -> Lista 1: %-12s | Lista 2: %-12s | Desglose: %-12s' % (
        m_pub_str, m_may_str, m_des_str
    ))
    if not pls_map['por_volumen']:
        if es_desg:
            print('      Proyección KP-24 -> Por Unidad: %-10s | Por Bulto: %-10s | Por Volumen: %-10s' % (
                m_des_str, m_pub_str, m_may_str
            ))
        else:
            print('      Proyección KP-24 -> Por Unidad: %-10s | Por Bulto: %-10s | Por Volumen: %-10s' % (
                m_pub_str, m_may_str, m_may_str
            ))

env.cr.rollback()
print('\n[OK] Diagnóstico finalizado (solo lectura, rollback ejecutado).')
__EOF_AUDIT__
cat > ~/tmp/KP-24/scripts/02_reestructurar_listas_precios.py <<'__EOF_AUDIT__'
"""
================================================================================
02 - REESTRUCTURACIÓN DE LISTAS: POR UNIDAD, POR BULTO Y POR VOLUMEN (KP-24)
================================================================================
Ejecuta la transformación acordada de listas de precios en Odoo:
1. Productos CON desglose (969 ítems):
   - Por Unidad (ARS)  = margen ex Desglose (fallback ex Público si margen7 <= 0)
   - Por Bulto (ARS)   = margen ex Público
   - Por Volumen (ARS) = margen ex Mayorista
2. Productos SIN desglose (resto del catálogo):
   - Por Unidad (ARS)  = margen ex Público
   - Por Bulto (ARS)   = margen ex Mayorista
   - Por Volumen (ARS) = margen ex Mayorista
3. Ciclo de vida (preservando IDs en contactos, cotizaciones y PoS):
   - Renombra 'Público (ARS)'   -> 'Por Unidad (ARS)'  (sequence=1)
   - Renombra 'Mayorista (ARS)' -> 'Por Bulto (ARS)'   (sequence=2)
   - Crea     'Por Volumen (ARS)'                      (sequence=3)
   - Ordena 30 Días (4), Licitación (5), Lista 5 (6), Lista 6 (7)
4. 100% Idempotente: si ya fue ejecutado previamente, no vuelve a rotar márgenes.
   Soporta DRY_RUN=1 (simulación con rollback) y DRY_RUN=0 (commit).
"""

h('02 - REESTRUCTURACIÓN DE LISTAS: POR UNIDAD, POR BULTO Y POR VOLUMEN (KP-24)')

DRY_RUN = get_dry_run()
FORCE_MIGRATE = os.environ.get('FORCE_MIGRATE', '0').strip().lower() in ('1', 'true', 'yes')
CHUNK_SIZE = 500

sub('Modo de Ejecución: %s' % ('DRY-RUN (Simulación / Rollback)' if DRY_RUN else 'PRODUCCIÓN (PERSISTENTE / COMMIT)'))

Pricelist = env['product.pricelist']
PricelistItem = env['product.pricelist.item']
Template = env['product.template']

desglose_data = get_desglose_payload()
pls_map = resolve_kiddie_pricelists(env)

# -------------------------------------------------------------------------
# 1. VALIDACIÓN DE ESTADO E IDEMPOTENCIA
# -------------------------------------------------------------------------
sub('1. Detección de Estado Actual e Idempotencia')

pl_publico_old = pls_map['publico_old']
pl_mayorista_old = pls_map['mayorista_old']
pl_desglose = pls_map['desglose']
pl_por_unidad = pls_map['por_unidad']
pl_por_bulto = pls_map['por_bulto']
pl_por_volumen = pls_map['por_volumen']

volumen_rules_count = PricelistItem.search_count([('pricelist_id', '=', pl_por_volumen.id)]) if pl_por_volumen else 0

already_migrated = bool(
    pl_por_unidad
    and pl_por_bulto
    and pl_por_volumen
    and volumen_rules_count > 0
    and not pl_publico_old
    and not pl_mayorista_old
)

# Verificar pre-requisito KP-13 (costos unitarios normalizados)
prods_all = Template.search_read([('default_code', '!=', False)], ['id', 'default_code', 'standard_price'])
prod_by_code = {p['default_code']: p for p in prods_all}
del prods_all
limpiar_memoria(env)

costo_bulto_pendiente = 0
for code, meta in desglose_data.items():
    costo_bulto, ub, costo_unit, _, _, _ = meta
    p = prod_by_code.get(code)
    if p and ub > 1 and abs(p['standard_price'] - costo_bulto) < 0.05 and abs(costo_bulto - costo_unit) > 0.1:
        costo_bulto_pendiente += 1

abort_run = False
if costo_bulto_pendiente > 50 and not FORCE_MIGRATE:
    print('[ERROR CRÍTICO] Hay %d productos con desglose cuyo standard_price aún tiene costo de BULTO.' % costo_bulto_pendiente)
    print('                Ejecutar primero KP-13 (costos_desglose) o forzar con FORCE_MIGRATE=1.')
    abort_run = True

# Campos copiables de product.pricelist.item
COPY_FIELDS = [
    f for f in [
        'applied_on', 'product_tmpl_id', 'product_id', 'categ_id',
        'min_quantity', 'date_start', 'date_end',
        'compute_price', 'fixed_price', 'percent_price',
        'base', 'base_pricelist_id',
        'price_discount', 'price_surcharge', 'price_round',
        'price_min_margin', 'price_max_margin',
    ] if f in PricelistItem._fields
]


def normalize_m2o(val):
    if isinstance(val, (list, tuple)):
        return val[0] if val else False
    return val or False


def snapshot_pricelist_items(pl):
    """Devuelve lista completa de dicts limpios y mapa {product_tmpl_id: dict} para reglas simples de producto."""
    if not pl:
        return [], {}
    rows = PricelistItem.search_read([('pricelist_id', '=', pl.id)], COPY_FIELDS, order='id asc')
    all_clean = []
    by_tmpl = {}
    for r in rows:
        clean = {}
        for k in COPY_FIELDS:
            val = r.get(k)
            if k in ('product_tmpl_id', 'product_id', 'categ_id', 'base_pricelist_id'):
                val = normalize_m2o(val)
            clean[k] = val
        all_clean.append(clean)
        if clean.get('applied_on') == '1_product' and clean.get('product_tmpl_id') and not clean.get('min_quantity'):
            # Conservar la primera regla base del template
            by_tmpl.setdefault(clean['product_tmpl_id'], dict(clean))
    return all_clean, by_tmpl


def make_formula_rule(margin_pct):
    vals = {
        'applied_on': '1_product',
        'compute_price': 'formula',
        'base': 'standard_price',
        'price_discount': round(-float(margin_pct), 4),
        'price_surcharge': 0.0,
        'price_round': 0.0,
        'price_min_margin': 0.0,
        'price_max_margin': 0.0,
    }
    return {k: v for k, v in vals.items() if k in PricelistItem._fields}


def rules_differ(existing_rec, target_vals):
    if existing_rec.compute_price != target_vals.get('compute_price'):
        return True
    if target_vals.get('compute_price') == 'formula':
        if existing_rec.base != target_vals.get('base'):
            return True
        if abs((existing_rec.price_discount or 0.0) - (target_vals.get('price_discount') or 0.0)) > 0.0005:
            return True
        if abs((existing_rec.price_surcharge or 0.0) - (target_vals.get('price_surcharge') or 0.0)) > 0.0005:
            return True
    elif target_vals.get('compute_price') == 'fixed':
        if abs((existing_rec.fixed_price or 0.0) - (target_vals.get('fixed_price') or 0.0)) > 0.005:
            return True
    elif target_vals.get('compute_price') == 'percentage':
        if abs((existing_rec.percent_price or 0.0) - (target_vals.get('percent_price') or 0.0)) > 0.0005:
            return True
    return False


if not abort_run:
    if already_migrated:
        print('[IDEMPOTENCIA] Las listas "%s", "%s" y "%s" (%d reglas) ya están migradas.' % (
            NAME_POR_UNIDAD, NAME_POR_BULTO, NAME_POR_VOLUMEN, volumen_rules_count
        ))
        print('               No se vuelven a rotar márgenes para evitar desplazamientos duplicados.')
        pl_unidad = pl_por_unidad
        pl_bulto = pl_por_bulto
        pl_volumen = pl_por_volumen
    else:
        pl_src_pub = pl_publico_old or pl_por_unidad
        pl_src_may = pl_mayorista_old or pl_por_bulto

        if not pl_src_pub or not pl_src_may:
            print('[ERROR CRÍTICO] No se encontraron las listas base Público (%s) o Mayorista (%s).' % (
                pl_src_pub, pl_src_may
            ))
            abort_run = True

if not abort_run and not already_migrated:
    # ---------------------------------------------------------------------
    # 2. FOTO EN MEMORIA ANTES DE MODIFICAR NINGUNA REGLA
    # ---------------------------------------------------------------------
    sub('2. Captura de Snapshot Original (Público, Mayorista y Desglose)')
    pub_all_rules, orig_pub_by_tmpl = snapshot_pricelist_items(pl_src_pub)
    may_all_rules, orig_may_by_tmpl = snapshot_pricelist_items(pl_src_may)
    _, orig_des_by_tmpl = snapshot_pricelist_items(pl_desglose)

    print('  Reglas leídas de Público   (ID %s): %d (%d por producto)' % (
        pl_src_pub.id, len(pub_all_rules), len(orig_pub_by_tmpl)
    ))
    print('  Reglas leídas de Mayorista (ID %s): %d (%d por producto)' % (
        pl_src_may.id, len(may_all_rules), len(orig_may_by_tmpl)
    ))
    print('  Reglas leídas de Desglose  (ID %s): %d por producto' % (
        pl_desglose.id if pl_desglose else 'N/A', len(orig_des_by_tmpl)
    ))

    currency_ars = pl_src_pub.currency_id or env.company.currency_id
    company_id = pl_src_pub.company_id.id or env.company.id

    # ---------------------------------------------------------------------
    # 3. CREACIÓN Y CARGA DE "POR VOLUMEN (ARS)" (copia íntegra ex Mayorista)
    # ---------------------------------------------------------------------
    sub('3. Configuración de "%s" (Base ex Mayorista)' % NAME_POR_VOLUMEN)
    pl_volumen = pl_por_volumen
    if not pl_volumen:
        pl_volumen = Pricelist.create({
            'name': NAME_POR_VOLUMEN,
            'currency_id': currency_ars.id,
            'company_id': company_id,
            'sequence': 3,
            'active': True,
        })
        print('  [+] Lista creada: [ID %s] %s' % (pl_volumen.id, NAME_POR_VOLUMEN))
    else:
        pl_volumen.write({'active': True, 'sequence': 3})
        print('  [*] Lista existente reutilizada: [ID %s] %s' % (pl_volumen.id, pl_volumen.name))

    set_pricelist_name_all_langs(env, pl_volumen, NAME_POR_VOLUMEN)

    prev_vol_items = PricelistItem.search([('pricelist_id', '=', pl_volumen.id)])
    if prev_vol_items:
        print('  -> Limpiando %d reglas previas en %s...' % (len(prev_vol_items), NAME_POR_VOLUMEN))
        prev_vol_items.unlink()
        limpiar_memoria(env)

    vol_to_create = []
    vol_covered_tmpls = set()
    for r in may_all_rules:
        item_vals = dict(r, pricelist_id=pl_volumen.id)
        vol_to_create.append(item_vals)
        if r.get('product_tmpl_id'):
            vol_covered_tmpls.add(r['product_tmpl_id'])

    # Asegurar cobertura de los 969 de desglose si alguno no estaba en Mayorista
    vol_fallback_added = 0
    for code, meta in desglose_data.items():
        p = prod_by_code.get(code)
        if not p or p['id'] in vol_covered_tmpls:
            continue
        _, _, _, _, m_may, _ = meta
        fb = make_formula_rule(m_may)
        fb.update({'pricelist_id': pl_volumen.id, 'product_tmpl_id': p['id']})
        vol_to_create.append(fb)
        vol_covered_tmpls.add(p['id'])
        vol_fallback_added += 1

    print('  -> Insertando %d reglas en "%s" en bloques de %d...' % (
        len(vol_to_create), NAME_POR_VOLUMEN, CHUNK_SIZE
    ))
    for i in range(0, len(vol_to_create), CHUNK_SIZE):
        PricelistItem.create(vol_to_create[i:i + CHUNK_SIZE])
        limpiar_memoria(env)

    print('  [OK] "%s" cargada con %d reglas (%d desde fallback KP-13).' % (
        NAME_POR_VOLUMEN, len(vol_to_create), vol_fallback_added
    ))

    # ---------------------------------------------------------------------
    # 4. RENOMBRAR PÚBLICO -> "POR UNIDAD (ARS)" + INTEGRAR 969 DESGLOSES
    # ---------------------------------------------------------------------
    sub('4. Configuración de "%s" (Renombrando ID %s + 969 márgenes Desglose)' % (
        NAME_POR_UNIDAD, pl_src_pub.id
    ))
    pl_unidad = pl_src_pub
    pl_unidad.write({'active': True, 'sequence': 1})
    set_pricelist_name_all_langs(env, pl_unidad, NAME_POR_UNIDAD)

    desg_tmpl_ids = [prod_by_code[c]['id'] for c in desglose_data if c in prod_by_code]
    existing_unidad_items = PricelistItem.search([
        ('pricelist_id', '=', pl_unidad.id),
        ('applied_on', '=', '1_product'),
        ('product_tmpl_id', 'in', desg_tmpl_ids),
    ], order='id asc')
    unidad_item_by_tmpl = {}
    unidad_dups = PricelistItem.browse()
    for it in existing_unidad_items:
        if not it.min_quantity:
            if it.product_tmpl_id.id not in unidad_item_by_tmpl:
                unidad_item_by_tmpl[it.product_tmpl_id.id] = it
            else:
                unidad_dups |= it
    if unidad_dups:
        print('  -> Eliminando %d reglas duplicadas previas en Por Unidad...' % len(unidad_dups))
        unidad_dups.unlink()

    unidad_updated = 0
    unidad_created_vals = []
    unidad_unchanged = 0
    unidad_from_db_desg = 0
    unidad_from_fallback = 0

    for code, meta in desglose_data.items():
        p = prod_by_code.get(code)
        if not p:
            continue
        tmpl_id = p['id']
        _, ub, _, m_pub, _, m_des = meta

        des_rule = orig_des_by_tmpl.get(tmpl_id)
        # Usar regla de la lista Desglose de Odoo salvo que falte o tenga la fórmula pre-KP-13 dividida por bulto
        use_db_des = False
        if des_rule:
            if des_rule.get('compute_price') == 'fixed':
                use_db_des = True
            elif des_rule.get('compute_price') == 'formula' and des_rule.get('base') == 'standard_price':
                if not (ub > 1 and (des_rule.get('price_discount') or 0.0) > 0):
                    use_db_des = True

        if use_db_des:
            target_vals = dict(des_rule)
            unidad_from_db_desg += 1
        else:
            margen_eff = m_des if m_des > 0 else m_pub
            target_vals = make_formula_rule(margen_eff)
            target_vals['product_tmpl_id'] = tmpl_id
            unidad_from_fallback += 1

        existing_it = unidad_item_by_tmpl.get(tmpl_id)
        if existing_it:
            if rules_differ(existing_it, target_vals):
                existing_it.write(target_vals)
                unidad_updated += 1
            else:
                unidad_unchanged += 1
        else:
            target_vals['pricelist_id'] = pl_unidad.id
            unidad_created_vals.append(target_vals)

    if unidad_created_vals:
        for i in range(0, len(unidad_created_vals), CHUNK_SIZE):
            PricelistItem.create(unidad_created_vals[i:i + CHUNK_SIZE])
            limpiar_memoria(env)

    print('  [OK] "%s" (ID %s): %d reglas actualizadas, %d creadas, %d sin cambios.' % (
        NAME_POR_UNIDAD, pl_unidad.id, unidad_updated, len(unidad_created_vals), unidad_unchanged
    ))
    print('       Origen márgenes desglose: %d desde lista Desglose Odoo | %d desde fallback KP-13.' % (
        unidad_from_db_desg, unidad_from_fallback
    ))

    # ---------------------------------------------------------------------
    # 5. RENOMBRAR MAYORISTA -> "POR BULTO (ARS)" + 969 EX PÚBLICO
    # ---------------------------------------------------------------------
    sub('5. Configuración de "%s" (Renombrando ID %s + 969 márgenes ex Público)' % (
        NAME_POR_BULTO, pl_src_may.id
    ))
    pl_bulto = pl_src_may
    pl_bulto.write({'active': True, 'sequence': 2})
    set_pricelist_name_all_langs(env, pl_bulto, NAME_POR_BULTO)

    existing_bulto_items = PricelistItem.search([
        ('pricelist_id', '=', pl_bulto.id),
        ('applied_on', '=', '1_product'),
        ('product_tmpl_id', 'in', desg_tmpl_ids),
    ], order='id asc')
    bulto_item_by_tmpl = {}
    bulto_dups = PricelistItem.browse()
    for it in existing_bulto_items:
        if not it.min_quantity:
            if it.product_tmpl_id.id not in bulto_item_by_tmpl:
                bulto_item_by_tmpl[it.product_tmpl_id.id] = it
            else:
                bulto_dups |= it
    if bulto_dups:
        print('  -> Eliminando %d reglas duplicadas previas en Por Bulto...' % len(bulto_dups))
        bulto_dups.unlink()

    bulto_updated = 0
    bulto_created_vals = []
    bulto_unchanged = 0
    bulto_from_db_pub = 0
    bulto_from_fallback = 0

    for code, meta in desglose_data.items():
        p = prod_by_code.get(code)
        if not p:
            continue
        tmpl_id = p['id']
        _, _, _, m_pub, _, _ = meta

        pub_rule = orig_pub_by_tmpl.get(tmpl_id)
        if pub_rule:
            target_vals = dict(pub_rule)
            bulto_from_db_pub += 1
        else:
            target_vals = make_formula_rule(m_pub)
            target_vals['product_tmpl_id'] = tmpl_id
            bulto_from_fallback += 1

        existing_it = bulto_item_by_tmpl.get(tmpl_id)
        if existing_it:
            if rules_differ(existing_it, target_vals):
                existing_it.write(target_vals)
                bulto_updated += 1
            else:
                bulto_unchanged += 1
        else:
            target_vals['pricelist_id'] = pl_bulto.id
            bulto_created_vals.append(target_vals)

    if bulto_created_vals:
        for i in range(0, len(bulto_created_vals), CHUNK_SIZE):
            PricelistItem.create(bulto_created_vals[i:i + CHUNK_SIZE])
            limpiar_memoria(env)

    print('  [OK] "%s" (ID %s): %d reglas actualizadas, %d creadas, %d sin cambios.' % (
        NAME_POR_BULTO, pl_bulto.id, bulto_updated, len(bulto_created_vals), bulto_unchanged
    ))
    print('       Origen márgenes bulto (969 desg.): %d desde Público Odoo | %d desde fallback KP-13.' % (
        bulto_from_db_pub, bulto_from_fallback
    ))

if not abort_run:
    # ---------------------------------------------------------------------
    # 6. ORDENAR SECUENCIAS DE LAS LISTAS ACTIVAS
    # ---------------------------------------------------------------------
    sub('6. Normalización de Orden (sequence) de Listas Activas')
    seq_targets = [
        (pl_unidad, 1),
        (pl_bulto, 2),
        (pl_volumen, 3),
        (pls_map['30_dias'], 4),
        (pls_map['licitacion'], 5),
        (pls_map['lista_5'], 6),
        (pls_map['lista_6'], 7),
        (pls_map['dolares'], 10),
    ]
    for pl_rec, seq_num in seq_targets:
        if pl_rec:
            if pl_rec.sequence != seq_num:
                pl_rec.write({'sequence': seq_num})
            act_tag = '' if pl_rec.active else ' [ARCHIVADA]'
            print('  Seq %2d -> [ID %-3s] %s%s (%d reglas)' % (
                seq_num, pl_rec.id, pl_rec.name, act_tag,
                PricelistItem.search_count([('pricelist_id', '=', pl_rec.id)])
            ))

# -------------------------------------------------------------------------
# 7. CONTROL TRANSACCIONAL
# -------------------------------------------------------------------------
sub('7. Control Transaccional')
if abort_run:
    env.cr.rollback()
    print('[ABORTADO] Se ejecutó ROLLBACK por pre-requisitos pendientes.')
elif DRY_RUN:
    env.cr.rollback()
    print('[SIMULACIÓN COMPLETADA] Rollback ejecutado. Ningún dato fue modificado en la base.')
    print('Para aplicar definitivamente, ejecutar con DRY_RUN=0.')
else:
    env.cr.commit()
    print('[PRODUCCIÓN / PERSISTIDO] Commit ejecutado exitosamente. Listas Por Unidad, Por Bulto y Por Volumen listas.')
__EOF_AUDIT__
cat > ~/tmp/KP-24/scripts/03_configurar_pos_y_archivar_desglose.py <<'__EOF_AUDIT__'
"""
================================================================================
03 - CONFIGURACIÓN DE PUNTO DE VENTA Y ARCHIVADO DE LISTA DESGLOSE (KP-24)
================================================================================
1. Reasigna a 'Por Unidad (ARS)' cualquier contacto (res.partner) que tuviera
   asignada directamente la lista 'Desglose - Venta por Unidad (ARS)'.
2. Verifica si alguna regla de otra lista usa 'Desglose' como base_pricelist_id.
3. En Punto de Venta (pos.config):
   - Habilita listas flexibles (use_pricelist = True).
   - Define 'Por Unidad (ARS)' como lista predeterminada si estaba vacía o en Desglose.
   - Agrega 'Por Unidad (ARS)', 'Por Bulto (ARS)' y 'Por Volumen (ARS)' en
     available_pricelist_ids y remueve 'Desglose'.
   - Protege con savepoint() por si algún PdV tiene una sesión abierta en caja.
4. Archiva 'Desglose - Venta por Unidad (ARS)' (active = False) conservando sus
   reglas históricas sin eliminar el registro.
Soporta DRY_RUN=1 (simulación con rollback) y DRY_RUN=0 (commit).
"""

h('03 - CONFIGURACIÓN DE PUNTO DE VENTA Y ARCHIVADO DE LISTA DESGLOSE (KP-24)')

DRY_RUN = get_dry_run()
sub('Modo de Ejecución: %s' % ('DRY-RUN (Simulación / Rollback)' if DRY_RUN else 'PRODUCCIÓN (PERSISTENTE / COMMIT)'))

Pricelist = env['product.pricelist']
PricelistItem = env['product.pricelist.item']
Partner = env['res.partner']

pls_map = resolve_kiddie_pricelists(env)
pl_unidad = pls_map['por_unidad'] or pls_map['publico_old']
pl_bulto = pls_map['por_bulto'] or pls_map['mayorista_old']
pl_volumen = pls_map['por_volumen']
pl_desglose = pls_map['desglose']

abort_pos = False
if not pl_unidad or not pl_bulto:
    print('[ERROR CRÍTICO] No se encontraron las listas Por Unidad / Público o Por Bulto / Mayorista.')
    abort_pos = True

# En DRY_RUN=1 (corrido en lote luego del rollback del script 02), crear cabecera temporal
# de Por Volumen en memoria para validar realmente las restricciones ORM de pos.config.
if not abort_pos and not pl_volumen:
    if DRY_RUN:
        pl_volumen = Pricelist.create({
            'name': NAME_POR_VOLUMEN,
            'currency_id': pl_unidad.currency_id.id,
            'company_id': pl_unidad.company_id.id or env.company.id,
            'sequence': 3,
            'active': True,
        })
        print('  [SIMULACIÓN] Creada cabecera temporal en memoria para "%s" (ID %s) para probar pos.config.' % (
            NAME_POR_VOLUMEN, pl_volumen.id
        ))
    else:
        print('[ERROR CRÍTICO] No existe "%s". Ejecutar primero el script 02 con DRY_RUN=0.' % NAME_POR_VOLUMEN)
        abort_pos = True

if not abort_pos:
    # ---------------------------------------------------------------------
    # 1. REASIGNAR CONTACTOS QUE APUNTEN A DESGLOSE
    # ---------------------------------------------------------------------
    sub('1. Verificación de Contactos (res.partner) con Lista Desglose')
    if pl_desglose:
        partners_with_desglose = find_partners_with_pricelist(env, pl_desglose.id)
        if partners_with_desglose:
            if 'specific_property_product_pricelist' in Partner._fields:
                partners_with_desglose.write({'specific_property_product_pricelist': pl_unidad.id})
            else:
                partners_with_desglose.write({'property_product_pricelist': pl_unidad.id})
            print('  [+] Reasignados %d contactos de Desglose -> %s (ID %s).' % (
                len(partners_with_desglose), pl_unidad.name, pl_unidad.id
            ))
        else:
            print('  [OK] Ningún contacto tenía asignada directamente la lista Desglose.')
    else:
        print('  [INFO] No existe lista Desglose en la base.')

    # ---------------------------------------------------------------------
    # 2. REGLAS DEPENDIENTES (base_pricelist_id)
    # ---------------------------------------------------------------------
    sub('2. Verificación de Reglas Dependientes (base_pricelist_id)')
    if pl_desglose and 'base_pricelist_id' in PricelistItem._fields:
        dep_items = PricelistItem.search([
            ('base', '=', 'pricelist'),
            ('base_pricelist_id', '=', pl_desglose.id),
        ])
        if dep_items:
            dep_items.write({'base_pricelist_id': pl_unidad.id})
            print('  [+] Reapuntadas %d reglas dependientes hacia %s.' % (len(dep_items), pl_unidad.name))
        else:
            print('  [OK] Ninguna otra lista usa Desglose como lista base.')

    # ---------------------------------------------------------------------
    # 3. ACTUALIZACIÓN DE PUNTO DE VENTA (pos.config)
    # ---------------------------------------------------------------------
    sub('3. Configuración de Listas en Punto de Venta (pos.config)')
    pos_bloqueados_desglose = []

    if 'pos.config' in env:
        PosConfig = env['pos.config']
        configs = PosConfig.search([
            '|',
            ('company_id', '=', env.company.id),
            ('company_id', '=', False),
        ])
        print('  Puntos de Venta a verificar: %d' % len(configs))

        target_pos_pls = [pl_unidad.id, pl_bulto.id, pl_volumen.id]

        for cfg in configs:
            open_sessions = []
            if 'pos.session' in env:
                open_sessions = env['pos.session'].search([
                    ('config_id', '=', cfg.id),
                    ('state', '!=', 'closed'),
                ])

            vals_pos = {}
            if has_field('pos.config', 'use_pricelist') and not cfg.use_pricelist:
                vals_pos['use_pricelist'] = True

            if has_field('pos.config', 'pricelist_id'):
                if not cfg.pricelist_id or (pl_desglose and cfg.pricelist_id.id == pl_desglose.id):
                    vals_pos['pricelist_id'] = pl_unidad.id

            if has_field('pos.config', 'available_pricelist_ids'):
                current_ids = list(cfg.available_pricelist_ids.ids)
                new_ids = []
                # Primero las 3 listas principales en orden
                for tid in target_pos_pls:
                    if tid not in new_ids:
                        new_ids.append(tid)
                # Conservar otras listas activas que ya estuvieran habilitadas (excepto Desglose)
                for cid in current_ids:
                    if pl_desglose and cid == pl_desglose.id:
                        continue
                    if cid not in new_ids:
                        new_ids.append(cid)

                if set(current_ids) != set(new_ids):
                    vals_pos['available_pricelist_ids'] = [(6, 0, new_ids)]

            if not vals_pos:
                print('  * [ID %s] %s -> Ya configurado correctamente.' % (cfg.id, cfg.name))
                continue

            try:
                with env.cr.savepoint():
                    cfg.write(vals_pos)
                print('  * [ID %s] %s -> Actualizado con éxito (Defecto: %s | Disponibles: %s).' % (
                    cfg.id, cfg.name,
                    cfg.pricelist_id.name if has_field('pos.config', 'pricelist_id') and cfg.pricelist_id else 'N/A',
                    cfg.available_pricelist_ids.mapped('name') if has_field('pos.config', 'available_pricelist_ids') else []
                ))
            except Exception as e:
                sess_names = open_sessions.mapped('name') if open_sessions else []
                print('  [AVISO] No se pudo actualizar el PdV "%s" (sesiones abiertas: %s): %s' % (
                    cfg.name, sess_names, e
                ))
                print('          -> Cerrar la sesión de caja y re-ejecutar el script 03.')
                if pl_desglose and (
                    (has_field('pos.config', 'pricelist_id') and cfg.pricelist_id.id == pl_desglose.id)
                    or (has_field('pos.config', 'available_pricelist_ids') and pl_desglose.id in cfg.available_pricelist_ids.ids)
                ):
                    pos_bloqueados_desglose.append(cfg.name)
    else:
        print('  [INFO] El módulo point_of_sale no está instalado.')

    # ---------------------------------------------------------------------
    # 4. ARCHIVAR "DESGLOSE - VENTA POR UNIDAD (ARS)"
    # ---------------------------------------------------------------------
    sub('4. Archivado de Lista "Desglose - Venta por Unidad (ARS)"')
    if not pl_desglose:
        print('  [INFO] No se encontró lista Desglose para archivar.')
    elif not pl_desglose.active:
        print('  [OK] La lista [ID %s] "%s" ya se encontraba archivada (active=False).' % (
            pl_desglose.id, pl_desglose.name
        ))
    elif pos_bloqueados_desglose:
        print('  [AVISO] Se pospone archivar Desglose porque sigue vinculada a PdV con sesión abierta: %s' % pos_bloqueados_desglose)
    else:
        try:
            with env.cr.savepoint():
                pl_desglose.write({'active': False})
            print('  [OK] Lista [ID %s] "%s" archivada correctamente (active=False, reglas preservadas).' % (
                pl_desglose.id, pl_desglose.name
            ))
        except Exception as e:
            print('  [AVISO] Odoo impidió archivar la lista Desglose: %s' % e)

# -------------------------------------------------------------------------
# 5. CONTROL TRANSACCIONAL
# -------------------------------------------------------------------------
sub('5. Control Transaccional')
if abort_pos:
    env.cr.rollback()
    print('[ABORTADO] Rollback ejecutado.')
elif DRY_RUN:
    env.cr.rollback()
    print('[SIMULACIÓN COMPLETADA] Rollback ejecutado. Ningún dato fue persistido.')
    print('Para aplicar definitivamente, ejecutar con DRY_RUN=0.')
else:
    env.cr.commit()
    print('[PRODUCCIÓN / PERSISTIDO] Commit ejecutado exitosamente. PdV actualizado y Desglose archivada.')
__EOF_AUDIT__
cat > ~/tmp/KP-24/scripts/04_simulacion_y_verificacion_kp24.py <<'__EOF_AUDIT__'
"""
================================================================================
04 - SIMULACIÓN DE VENTAS Y VERIFICACIÓN INTEGRAL KP-24
================================================================================
Script 100% SOLO LECTURA (termina siempre con env.cr.rollback()).
Funciona tanto ANTES del commit (proyectando en memoria los casos testigo) como
DESPUÉS del commit (auditando los valores reales persistidos en la base):
- Verifica productos CON desglose (ej. Cartulina Chambril [2675], Goma [37324], [710]):
    * Por Unidad  (1 Unidad)   = Costo Unitario * (1 + Margen ex Desglose)
    * Por Bulto   (1 Bulto xN) = Costo Unitario * (1 + Margen ex Público)   * N
    * Por Volumen (1 Bulto xN) = Costo Unitario * (1 + Margen ex Mayorista) * N
- Verifica productos SIN desglose (ej. Bolígrafo, [1051], [38552]):
    * Por Unidad  = Costo * (1 + Margen ex Público)
    * Por Bulto   = Costo * (1 + Margen ex Mayorista)
    * Por Volumen = Costo * (1 + Margen ex Mayorista)
- Verifica estado de Desglose (archivada) y configuración de Punto de Venta.
"""

h('04 - SIMULACIÓN DE VENTAS Y VERIFICACIÓN INTEGRAL KP-24')

Pricelist = env['product.pricelist']
PricelistItem = env['product.pricelist.item']
Template = env['product.template']

desglose_data = get_desglose_payload()
pls_map = resolve_kiddie_pricelists(env)

base_uom = env.ref('uom.product_uom_unit', raise_if_not_found=False)
if not base_uom:
    base_uom = env['uom.uom'].search([('name', 'in', ['Units', 'Unidades', 'Unit(s)'])], limit=1)

already_migrated = bool(
    pls_map['por_unidad']
    and pls_map['por_bulto']
    and pls_map['por_volumen']
    and not pls_map['publico_old']
    and not pls_map['mayorista_old']
)

sub('1. Estado Detectado: %s' % (
    'VERIFICACIÓN POST-COMMIT (Datos reales en BD)'
    if already_migrated
    else 'SIMULACIÓN EN MEMORIA PRE-COMMIT (Con rollback final)'
))

# Seleccionar productos testigo (CON desglose y SIN desglose)
boligrafo = Template.search([
    ('name', 'ilike', 'BOLIGRAFO'),
    ('default_code', '!=', False),
    ('default_code', 'not in', list(desglose_data.keys())),
], limit=1)

witness_con_desglose = ['2675', '37324', '710']
witness_sin_desglose = ['1051', '38552']
if boligrafo and boligrafo.default_code not in witness_sin_desglose:
    witness_sin_desglose.insert(0, boligrafo.default_code)

all_witness_codes = witness_con_desglose + witness_sin_desglose
witness_tmpls = {
    t.default_code: t
    for t in Template.search([('default_code', 'in', all_witness_codes)])
}


def read_rule_discount(pl, tmpl_id):
    if not pl:
        return None
    it = PricelistItem.search([
        ('pricelist_id', '=', pl.id),
        ('applied_on', '=', '1_product'),
        ('product_tmpl_id', '=', tmpl_id),
    ], limit=1)
    if not it or it.compute_price != 'formula' or it.base != 'standard_price':
        return None
    return it.price_discount


expected_margins = {}

if already_migrated:
    pl_unidad = pls_map['por_unidad']
    pl_bulto = pls_map['por_bulto']
    pl_volumen = pls_map['por_volumen']
    pl_desg = pls_map['desglose']

    for code, tmpl in witness_tmpls.items():
        if code in desglose_data:
            _, ub, _, m_pub_fb, m_may_fb, m_des_fb = desglose_data[code]
            d_des = read_rule_discount(pl_desg, tmpl.id)
            if d_des is not None and not (ub > 1 and d_des > 0):
                exp_u = -d_des
            else:
                exp_u = m_des_fb if m_des_fb > 0 else m_pub_fb
            d_bul = read_rule_discount(pl_bulto, tmpl.id)
            d_vol = read_rule_discount(pl_volumen, tmpl.id)
            exp_b = -d_bul if d_bul is not None else m_pub_fb
            exp_v = -d_vol if d_vol is not None else m_may_fb
        else:
            d_uni = read_rule_discount(pl_unidad, tmpl.id)
            d_bul = read_rule_discount(pl_bulto, tmpl.id)
            exp_u = -d_uni if d_uni is not None else 0.0
            exp_b = -d_bul if d_bul is not None else 0.0
            exp_v = exp_b
        expected_margins[code] = (exp_u, exp_b, exp_v)
else:
    # Simular en memoria exactamente la transformación de 02 sobre los productos testigo
    pl_unidad = pls_map['por_unidad'] or pls_map['publico_old']
    pl_bulto = pls_map['por_bulto'] or pls_map['mayorista_old']
    pl_desg = pls_map['desglose']
    pl_volumen = pls_map['por_volumen'] or Pricelist.create({
        'name': NAME_POR_VOLUMEN,
        'currency_id': pl_unidad.currency_id.id,
        'company_id': pl_unidad.company_id.id or env.company.id,
        'sequence': 3,
    })

    for code, tmpl in witness_tmpls.items():
        d_pub = read_rule_discount(pl_unidad, tmpl.id)
        d_may = read_rule_discount(pl_bulto, tmpl.id)
        d_des = read_rule_discount(pl_desg, tmpl.id)

        if code in desglose_data:
            _, ub, _, m_pub_fb, m_may_fb, m_des_fb = desglose_data[code]
            m_pub = -d_pub if d_pub is not None else m_pub_fb
            m_may = -d_may if d_may is not None else m_may_fb
            if d_des is not None and not (ub > 1 and d_des > 0):
                m_des = -d_des
            else:
                m_des = m_des_fb if m_des_fb > 0 else m_pub_fb
            exp_u, exp_b, exp_v = m_des, m_pub, m_may
        else:
            m_pub = -d_pub if d_pub is not None else 0.0
            m_may = -d_may if d_may is not None else 0.0
            exp_u, exp_b, exp_v = m_pub, m_may, m_may

        expected_margins[code] = (exp_u, exp_b, exp_v)

        for pl_t, m_val in [(pl_unidad, exp_u), (pl_bulto, exp_b), (pl_volumen, exp_v)]:
            it = PricelistItem.search([
                ('pricelist_id', '=', pl_t.id),
                ('applied_on', '=', '1_product'),
                ('product_tmpl_id', '=', tmpl.id),
            ], limit=1)
            vals = {
                'pricelist_id': pl_t.id,
                'applied_on': '1_product',
                'product_tmpl_id': tmpl.id,
                'compute_price': 'formula',
                'base': 'standard_price',
                'price_discount': round(-float(m_val), 4),
            }
            if it:
                it.write(vals)
            else:
                PricelistItem.create(vals)

# -------------------------------------------------------------------------
# 2. EJECUCIÓN DE PRUEBAS DE PRECIO EN MOTOR ODOO
# -------------------------------------------------------------------------
sub('2. Validación Matemática en Motor de Listas de Odoo')

resumen_tabla = []
errores_detectados = 0

for code in all_witness_codes:
    tmpl = witness_tmpls.get(code)
    if not tmpl:
        continue

    es_desg = code in desglose_data
    exp_u, exp_b, exp_v = expected_margins[code]
    variant = tmpl.product_variant_id
    costo = tmpl.standard_price

    uom_bulto_rec = base_uom
    factor_bulto = 1.0
    if 'uom_ids' in tmpl._fields and tmpl.uom_ids:
        bultos = tmpl.uom_ids.filtered(
            lambda u: 'bulto' in u.name.lower() or 'caja' in u.name.lower() or 'pack' in u.name.lower()
        )
        if bultos:
            uom_bulto_rec = bultos[0]
            factor_bulto = getattr(uom_bulto_rec, 'relative_factor', 1.0) or 1.0

    # Evaluar en Odoo
    calc_u = calc_pricelist_price(pl_unidad, variant, 1.0, uom=base_uom)
    calc_b = calc_pricelist_price(pl_bulto, variant, 1.0, uom=uom_bulto_rec if es_desg else base_uom)
    calc_v = calc_pricelist_price(pl_volumen, variant, 1.0, uom=uom_bulto_rec if es_desg else base_uom)

    mult_bv = factor_bulto if es_desg else 1.0
    teo_u = round(costo * (1.0 + exp_u / 100.0), 2)
    teo_b = round(costo * (1.0 + exp_b / 100.0) * mult_bv, 2)
    teo_v = round(costo * (1.0 + exp_v / 100.0) * mult_bv, 2)

    ok_u = abs(calc_u - teo_u) <= 0.10
    ok_b = abs(calc_b - teo_b) <= 0.10
    ok_v = abs(calc_v - teo_v) <= 0.10
    all_ok = ok_u and ok_b and ok_v
    if not all_ok:
        errores_detectados += 1

    uom_bv_label = uom_bulto_rec.name if es_desg else (base_uom.name if base_uom else 'Unidades')

    print('\n  [%s] %s (%s)' % (code, tmpl.name[:50], 'CON DESGLOSE' if es_desg else 'SIN DESGLOSE'))
    print('    Costo unitario base: $ %.4f' % costo)
    print('    - Por Unidad  (+%6.2f%% | %-12s): Odoo=$ %10.2f vs Esperado=$ %10.2f -> %s' % (
        exp_u, base_uom.name if base_uom else 'Unidades', calc_u, teo_u, '[OK]' if ok_u else '[DIFF]'
    ))
    print('    - Por Bulto   (+%6.2f%% | %-12s): Odoo=$ %10.2f vs Esperado=$ %10.2f -> %s' % (
        exp_b, uom_bv_label, calc_b, teo_b, '[OK]' if ok_b else '[DIFF]'
    ))
    print('    - Por Volumen (+%6.2f%% | %-12s): Odoo=$ %10.2f vs Esperado=$ %10.2f -> %s' % (
        exp_v, uom_bv_label, calc_v, teo_v, '[OK]' if ok_v else '[DIFF]'
    ))

    resumen_tabla.append((
        code,
        'DESGLOSE' if es_desg else 'ESTÁNDAR',
        '+%.1f%% ($%.2f)' % (exp_u, calc_u),
        '+%.1f%% ($%.2f)' % (exp_b, calc_b),
        '+%.1f%% ($%.2f)' % (exp_v, calc_v),
        '[OK]' if all_ok else '[REVISAR]',
    ))

# -------------------------------------------------------------------------
# 3. TABLA RESUMEN Y ESTADO DE ARCHIVADO / PdV
# -------------------------------------------------------------------------
sub('3. Tabla Resumen de Verificación')
print('  %-8s | %-10s | %-20s | %-22s | %-22s | %-8s' % (
    'Código', 'Tipo', 'Por Unidad (1 u.)', 'Por Bulto', 'Por Volumen', 'Estado'
))
print('  ' + '-' * 102)
for row in resumen_tabla:
    print('  %-8s | %-10s | %-20s | %-22s | %-22s | %-8s' % row)

if already_migrated:
    sub('4. Auditoría Post-Commit de Listas y Punto de Venta')
    desg_rec = pls_map['desglose']
    print('  - Lista Desglose archivada : %s' % (
        'SÍ [OK]' if (not desg_rec or not desg_rec.active) else 'NO (Sigue activa - revisar script 03)'
    ))
    if 'pos.config' in env:
        for cfg in env['pos.config'].search([]):
            avail_names = cfg.available_pricelist_ids.mapped('name') if has_field('pos.config', 'available_pricelist_ids') else []
            print('  - PdV "%s": Defecto="%s" | Disponibles=%s' % (
                cfg.name,
                cfg.pricelist_id.name if has_field('pos.config', 'pricelist_id') and cfg.pricelist_id else 'N/A',
                avail_names,
            ))

env.cr.rollback()
print('\n[VERIFICACIÓN COMPLETADA] Rollback de seguridad ejecutado | Discrepancias: %d' % errores_detectados)
__EOF_AUDIT__
chmod +x ~/tmp/KP-24/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/KP-24:'; ls -R ~/tmp/KP-24 | head -50

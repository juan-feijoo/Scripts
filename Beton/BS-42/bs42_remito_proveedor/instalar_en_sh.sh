#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/bs42_remito_proveedor
mkdir -p ~/tmp/bs42_remito_proveedor/scripts && cd ~/tmp/bs42_remito_proveedor
cat > ~/tmp/bs42_remito_proveedor/run_all.sh <<'__EOF_AUDIT__'
#!/bin/bash
# Ejecuta todos los scripts scripts/[0-9]*.py con odoo-bin shell y genera un zip con los .txt resultantes.
# Uso:  bash ~/tmp/<tarea>/run_all.sh                 (usa $PGDATABASE o el odoo.conf del build; DRY_RUN=1 por defecto)
#       DB=nombre_base bash ~/tmp/<tarea>/run_all.sh
#       LOG_PATTERN='stock_voucher|l10n_ar_stock' bash ~/tmp/<tarea>/run_all.sh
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
  echo "DRY_RUN: ${DRY_RUN:-1 (default solo lectura)}"
  echo; echo "### odoo-bin --version"; odoo-bin --version 2>&1
  for repo in "$HOME/src/odoo" "$HOME/src/enterprise" "$HOME/src/user"; do
    [ -d "$repo/.git" ] && { echo; echo "### git $repo"; git -C "$repo" log -5 --oneline 2>&1; }
  done
  echo; echo "### git submodules / carpetas en src/user"
  ls -la "$HOME/src/user" 2>&1
  if [ -f "$HOME/src/user/.gitmodules" ]; then
    echo; echo "### .gitmodules en src/user"
    cat "$HOME/src/user/.gitmodules" 2>&1
  fi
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
cat > ~/tmp/bs42_remito_proveedor/scripts/_lib.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Helpers comunes. Se ejecuta dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
import ast
import base64
import html
import inspect
import os
import re
import traceback

import odoo

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA (editables por variable de entorno sin tocar archivo)
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', 'BETON')  # ilike sobre res.company.name
DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')
TARGET_MODULES = [
    m.strip()
    for m in os.environ.get('MODULES', 'stock_voucher').split(',')
    if m.strip()
]
VOUCHER_REQUIRED = os.environ.get('VOUCHER_REQUIRED', '1').strip().lower() not in ('0', 'false', 'no')
HIDE_NATIVE_GUIDE_NON_OUTGOING = (
    os.environ.get('HIDE_NATIVE_GUIDE', '1').strip().lower() not in ('0', 'false', 'no')
)

# Mapa de ayuda por si falta algún submódulo OCA / ADHOC en Odoo.sh
KNOWN_REPO_HINTS = {
    'web_ir_actions_act_multi': 'https://github.com/OCA/web.git (rama correspondiente a la versión del build)',
    'web_responsive': 'https://github.com/OCA/web.git',
    'web_dialog_size': 'https://github.com/OCA/web.git',
    'stock_voucher': 'https://github.com/ingadhoc/stock.git',
    'stock_ux': 'https://github.com/ingadhoc/stock.git',
    'stock_Picking_invoice_link': 'https://github.com/OCA/stock-logistics-workflow.git',
    'l10n_ar_stock_ux': 'https://github.com/ingadhoc/argentina-sale.git',
    'l10n_ar_sale': 'https://github.com/ingadhoc/argentina-sale.git',
    'purchase_stock_ux': 'https://github.com/ingadhoc/purchase.git',
    'purchase_ux': 'https://github.com/ingadhoc/purchase.git',
    'sale_ux': 'https://github.com/ingadhoc/sale.git',
    'account_ux': 'https://github.com/ingadhoc/account-financial-tools.git',
    'l10n_ar_ux': 'https://github.com/ingadhoc/odoo-argentina-ce.git',
    'l10n_ar_edi_ux': 'https://github.com/ingadhoc/odoo-argentina-ce.git',
    'base_ux': 'https://github.com/ingadhoc/miscellaneous.git',
    'report_aeroo': 'https://github.com/ingadhoc/aeroo_reports.git',
}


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
        print('!! No se encontró compañía ilike %r, usando env.company=%s' % (name, env.company.name))
        return env.company
    if len(companies) > 1:
        print('!! Varias compañías coinciden, uso la primera: %s' % companies.mapped('name'))
    return companies[0]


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


def chatter(record):
    """Mensajes + tracking de un registro (quién cambió qué y cuándo)."""
    msgs = env['mail.message'].search([('model', '=', record._name), ('res_id', '=', record.id)], order='date, id')
    for msg in msgs:
        print('  [%s] id=%s tipo=%s autor=%s subtype=%s' % (msg.date, msg.id, msg.message_type,
                                                            msg.author_id.display_name, msg.subtype_id.name))
        body = strip_html(msg.body)
        if body:
            print('      cuerpo: %s' % body[:2000])
        for t in msg.tracking_value_ids:
            fname = t.field_id.name if 'field_id' in t._fields else '?'
            old = t.old_value_char or t.old_value_integer or t.old_value_float or t.old_value_datetime
            new = t.new_value_char or t.new_value_integer or t.new_value_float or t.new_value_datetime
            print('      tracking: %s: %r -> %r' % (fname, old, new))


def method_sources(model, methods, only_custom=True):
    """Para cada método, lista qué módulos lo definen (MRO) e imprime la fuente de los no core."""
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


def scan_disk_manifests():
    """Escanea todos los addons-path activos en Odoo y devuelve dict {module_name: info}."""
    found = {}
    paths = list(getattr(odoo.addons, '__path__', []))
    user_dir = os.path.expanduser('~/src/user')
    if os.path.isdir(user_dir) and user_dir not in paths:
        paths.append(user_dir)
    for base_path in paths:
        if not os.path.isdir(base_path):
            continue
        for entry in sorted(os.listdir(base_path)):
            mod_dir = os.path.join(base_path, entry)
            manifest_file = os.path.join(mod_dir, '__manifest__.py')
            if os.path.isdir(mod_dir) and os.path.isfile(manifest_file):
                if entry in found:
                    continue
                try:
                    with open(manifest_file, 'r', encoding='utf-8') as fh:
                        data = ast.literal_eval(fh.read())
                    found[entry] = {
                        'path': mod_dir,
                        'version': data.get('version', ''),
                        'depends': data.get('depends', []) or [],
                        'external_dependencies': data.get('external_dependencies', {}) or {},
                        'installable': data.get('installable', True),
                        'auto_install': data.get('auto_install', False),
                        'author': data.get('author', ''),
                    }
                except Exception as exc:
                    found[entry] = {
                        'path': mod_dir,
                        'error': str(exc),
                        'depends': [],
                        'external_dependencies': {},
                        'installable': False,
                    }
    return found


def resolve_dep_tree(root_modules, disk_manifests):
    """Resuelve recursivamente todas las dependencias de `root_modules` usando `disk_manifests`."""
    visited = []
    missing = []
    edges = {}

    def _visit(mod_name, required_by=None):
        if mod_name in visited:
            return
        visited.append(mod_name)
        info = disk_manifests.get(mod_name)
        if not info:
            missing.append((mod_name, required_by))
            return
        if not info.get('installable', True):
            missing.append((mod_name, '%s [installable=False en manifest]' % (required_by or 'target')))
            return
        deps = info.get('depends', [])
        edges[mod_name] = deps
        for dep in deps:
            _visit(dep, required_by=mod_name)

    for rm in root_modules:
        _visit(rm, required_by='TARGET_MODULES')
    return visited, missing, edges
__EOF_AUDIT__
cat > ~/tmp/bs42_remito_proveedor/scripts/01_relevamiento_addons_y_deps.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 01 - Relevamiento en disco y BD de addons-path, stock_voucher y árbol completo de dependencias
# SOLO LECTURA (hace rollback al final incluso tras simular update_list).

h('01 - RELEVAMIENTO DE ADDONS-PATH Y ÁRBOL DE DEPENDENCIAS (SOLO LECTURA)')
print('Versión Odoo server_version_info : %s' % (odoo.release.version_info,))
print('Base de datos actual             : %s' % env.cr.dbname)
print('Módulos objetivo (TARGET_MODULES): %s' % TARGET_MODULES)

sub('1. Paths configurados en odoo.addons.__path__')
for p in getattr(odoo.addons, '__path__', []):
    print('  - %s (existe=%s)' % (p, os.path.isdir(p)))

user_root = os.path.expanduser('~/src/user')
sub('2. Contenido de ~/src/user (repositorios / submódulos clonados)')
if os.path.isdir(user_root):
    for item in sorted(os.listdir(user_root)):
        full_p = os.path.join(user_root, item)
        is_mod = os.path.isfile(os.path.join(full_p, '__manifest__.py'))
        is_git = os.path.exists(os.path.join(full_p, '.git'))
        sub_mods = []
        if os.path.isdir(full_p) and not is_mod:
            sub_mods = [
                d for d in sorted(os.listdir(full_p))
                if os.path.isfile(os.path.join(full_p, d, '__manifest__.py'))
            ]
        print('  %-40s dir=%-5s mod=%-5s git=%-5s sub_addons=%s' % (
            item, os.path.isdir(full_p), is_mod, is_git,
            ('%d: %s' % (len(sub_mods), ', '.join(sub_mods[:15]) + ('...' if len(sub_mods) > 15 else '')))
            if sub_mods else '-'
        ))
else:
    print('  (No existe ~/src/user en este entorno)')

disk_manifests = scan_disk_manifests()
sub('3. Módulos ADHOC / OCA / Stock detectados en disco (addons-path activo)')
interesting = [
    'l10n_ar', 'l10n_ar_edi', 'l10n_ar_stock', 'l10n_ar_stock_ux',
    'stock_voucher', 'stock_ux', 'stock_declared_value', 'stock_batch_picking_ux',
    'purchase_stock_ux', 'purchase_ux', 'web_ir_actions_act_multi', 'report_aeroo',
]
for mname in interesting:
    info = disk_manifests.get(mname)
    if info:
        print('  [EN DISCO] %-30s v=%-14s installable=%-5s path=%s' % (
            mname, info.get('version', '?'), info.get('installable', True), info.get('path', '?')
        ))
        print('             depends=%s' % info.get('depends', []))
        if info.get('external_dependencies'):
            print('             external_dependencies=%s' % info.get('external_dependencies'))
    else:
        print('  [NO ESTÁ ] %-30s (no visible en odoo.addons.__path__)' % mname)

# Advertencia clave en Odoo.sh: si clonaron una carpeta contenedora en src/user que NO está en addons-path
if os.path.isdir(user_root):
    not_in_addons_path = []
    active_paths = set(os.path.abspath(p) for p in getattr(odoo.addons, '__path__', []))
    for item in sorted(os.listdir(user_root)):
        sub_dir = os.path.join(user_root, item)
        if os.path.isdir(sub_dir) and not os.path.isfile(os.path.join(sub_dir, '__manifest__.py')):
            has_inner = any(
                os.path.isfile(os.path.join(sub_dir, d, '__manifest__.py'))
                for d in os.listdir(sub_dir)
                if os.path.isdir(os.path.join(sub_dir, d))
            )
            if has_inner and os.path.abspath(sub_dir) not in active_paths:
                not_in_addons_path.append(sub_dir)
    if not_in_addons_path:
        sub('!! ALERTA DE ADDONS-PATH EN ODOO.SH')
        for p in not_in_addons_path:
            print('  !! La carpeta %s contiene módulos pero NO está en odoo.addons.__path__!' % p)
            print('     En Odoo.sh hay que agregarla como submódulo git (Settings -> Submodules) o reiniciar/rebuild.')

sub('4. Resolución recursiva de dependencias para TARGET_MODULES = %s' % TARGET_MODULES)
visited, missing, edges = resolve_dep_tree(TARGET_MODULES, disk_manifests)

# Simulamos update_list en memoria (luego hacemos rollback) para ver el estado real contra ir.module.module
res_update = safe(env['ir.module.module'].update_list)
print('  Simulación update_list() en memoria (se hará rollback): %s' % (res_update,))

db_mods = {
    m.name: m
    for m in env['ir.module.module'].search([('name', 'in', visited)])
}

installed_list = []
to_install_list = []
problem_list = []

for mname in visited:
    rec = db_mods.get(mname)
    disk_info = disk_manifests.get(mname)
    if not disk_info:
        problem_list.append((mname, 'NO ENCONTRADO EN DISCO', KNOWN_REPO_HINTS.get(mname, 'Verificar repo OCA/ADHOC')))
    elif not disk_info.get('installable', True):
        problem_list.append((mname, 'installable=False en __manifest__.py', disk_info.get('path', '')))
    elif not rec:
        problem_list.append((mname, 'En disco pero no registrado por update_list()', disk_info.get('path', '')))
    elif rec.state == 'installed':
        installed_list.append((mname, rec.installed_version or disk_info.get('version', '')))
    elif rec.state in ('uninstalled', 'to install'):
        to_install_list.append((mname, disk_info.get('version', ''), disk_info.get('path', '')))
    else:
        problem_list.append((mname, 'Estado en BD = %s' % rec.state, disk_info.get('path', '')))

print('\n  [OK - YA INSTALADOS] (%d):' % len(installed_list))
for mname, ver in installed_list:
    print('    - %-32s (%s)' % (mname, ver))

print('\n  [LISTOS PARA INSTALAR EN DISCO] (%d):' % len(to_install_list))
for mname, ver, mpath in to_install_list:
    print('    + %-32s v=%-14s (%s)' % (mname, ver, mpath))

print('\n  [FALTANTES O CON PROBLEMA] (%d):' % len(problem_list))
if not problem_list:
    print('    Ninguno. Todas las dependencias están listas para instalar.')
else:
    for mname, reason, hint in problem_list:
        req_by = [k for k, deps in edges.items() if mname in deps]
        print('    !! %-30s -> %s | requerido por=%s | sugerencia: %s' % (mname, reason, req_by, hint))

# Rollback estricto: este script es 100% diagnóstico
env.cr.rollback()
print('\n[ROLLBACK OK] Relevamiento finalizado sin escribir en la base de datos.')
__EOF_AUDIT__
cat > ~/tmp/bs42_remito_proveedor/scripts/02_auditoria_picking_y_vistas.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Auditoría de Tipos de Operación (Recepciones/Entregas), campo nativo y vistas Studio
# SOLO LECTURA (cierra con rollback).

company = get_company()
h('02 - AUDITORÍA DE TIPOS DE OPERACIÓN Y VISTAS DE REMITO (%s)' % company.name)

sub('1. Compañías en la base')
for c in env['res.company'].search([]):
    dump(c, prefixes=['l10n_ar_'], names=['name', 'country_code', 'vat'])

sub('2. Tipos de Operación de Inventario (stock.picking.type) de %s' % company.name)
ptypes = env['stock.picking.type'].with_context(active_test=False).search([
    '|', ('company_id', '=', company.id), ('company_id', '=', False)
], order='company_id, sequence, id')
for pt in ptypes:
    sub('Picking Type: %s (id=%s, code=%s, active=%s)' % (pt.display_name, pt.id, pt.code, pt.active))
    dump(
        pt,
        prefixes=['l10n_ar_', 'voucher', 'book', 'x_studio_'],
        names=['name', 'code', 'sequence_code', 'warehouse_id', 'company_id', 'show_operations'],
    )

sub('3. Definición en BD (ir.model.fields) de campos de remito en stock.picking')
f_records = env['ir.model.fields'].search([
    ('model', '=', 'stock.picking'),
    '|', '|',
    ('name', 'ilike', 'delivery_guide'),
    ('name', 'ilike', 'voucher'),
    ('name', 'ilike', 'remito'),
])
for frec in f_records:
    print('  Campo %-38s ttype=%-10s state=%-8s readonly=%-5s store=%-5s write_uid=%s (%s)' % (
        frec.name, frec.ttype, frec.state, frec.readonly, frec.store,
        frec.write_uid.display_name, frec.write_date
    ))

sub('4. Vistas de stock.picking y stock.picking.type que tocan remitos o Studio')
views = env['ir.ui.view'].with_context(active_test=False).search([
    ('model', 'in', ['stock.picking', 'stock.picking.type']),
    '|', '|', '|',
    ('arch_db', 'ilike', 'l10n_ar_delivery_guide_number'),
    ('arch_db', 'ilike', 'voucher'),
    ('name', 'ilike', 'studio'),
    ('xml_id', 'ilike', 'studio'),
], order='model, priority, id')

if not views:
    print('  (No se encontraron vistas coincidentes)')
for v in views:
    sub('[Vista id=%s] model=%s active=%s priority=%s name=%s xml_id=%s' % (
        v.id, v.model, v.active, v.priority, v.name, v.xml_id
    ))
    print('  inherit_id: %s (id=%s)' % (v.inherit_id.display_name, v.inherit_id.id) if v.inherit_id else '  inherit_id: False')
    print('  write_uid : %s (%s)' % (v.write_uid.display_name, v.write_date))
    print(v.arch_db)

sub('5. Últimas 5 recepciones (incoming) para ver datos actuales')
pickings = env['stock.picking'].search([
    ('company_id', '=', company.id),
    ('picking_type_code', '=', 'incoming'),
], order='id desc', limit=5)
for pk in pickings:
    sub('Picking %s (id=%s, state=%s)' % (pk.name, pk.id, pk.state))
    dump(
        pk,
        prefixes=['l10n_ar_', 'voucher', 'x_studio_'],
        names=['name', 'partner_id', 'origin', 'picking_type_id', 'state', 'scheduled_date', 'date_done'],
    )

env.cr.rollback()
print('\n[ROLLBACK OK] Auditoría finalizada sin cambios.')
__EOF_AUDIT__
cat > ~/tmp/bs42_remito_proveedor/scripts/03_instalar_modulos.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 03 - Instalación controlada de TARGET_MODULES (por defecto: stock_voucher) y sus dependencias
# POR DEFECTO CORRE EN DRY_RUN = True (no instala ni hace commit; termina en rollback).
# Para ejecutar la instalación real: pasar DRY_RUN=0 en la variable de entorno.

h('03 - INSTALACIÓN CONTROLADA DE MÓDULOS (%s)' % ('DRY-RUN / SIMULACIÓN' if DRY_RUN else 'EJECUCIÓN REAL CON COMMIT'))
print('DRY_RUN        : %s' % DRY_RUN)
print('TARGET_MODULES : %s' % TARGET_MODULES)
print('DB             : %s' % env.cr.dbname)

disk_manifests = scan_disk_manifests()
visited, missing_disk, edges = resolve_dep_tree(TARGET_MODULES, disk_manifests)

sub('1. Actualizando catálogo de módulos (update_list)')
upd_res = safe(env['ir.module.module'].update_list)
print('  Resultado update_list() (updated, added): %s' % (upd_res,))

if missing_disk:
    sub('!! ABORTADO: FALTAN DEPENDENCIAS EN DISCO (ADDONS-PATH)')
    for mname, req_by in missing_disk:
        hint = KNOWN_REPO_HINTS.get(mname, 'Agregar el repositorio correspondiente en Odoo.sh -> Submodules')
        print('  - Falta módulo %-28s (requerido por %s) -> Repo sugerido: %s' % (mname, req_by, hint))
    env.cr.rollback()
    print('\n[ROLLBACK] No se realizó ningún cambio. Agregá el submódulo faltante en Odoo.sh y volvé a correr.')
else:
    mods_db = env['ir.module.module'].search([('name', 'in', visited)])
    by_name = {m.name: m for m in mods_db}

    not_in_db = [m for m in visited if m not in by_name]
    uninstallable = [m.name for m in mods_db if m.state == 'uninstallable']

    if not_in_db or uninstallable:
        sub('!! ABORTADO: MÓDULOS NO INSTALABLES EN IR.MODULE.MODULE')
        if not_in_db:
            print('  No registrados en ir.module.module tras update_list(): %s' % not_in_db)
            print('  (Revisar en 01_relevamiento si la carpeta en ~/src/user está fuera del addons-path de Odoo.sh)')
        if uninstallable:
            print('  En estado uninstallable: %s' % uninstallable)
        env.cr.rollback()
        print('\n[ROLLBACK] No se realizó ningún cambio.')
    else:
        already_installed = mods_db.filtered(lambda m: m.state == 'installed')
        to_install = mods_db.filtered(lambda m: m.state != 'installed')
        targets_records = env['ir.module.module'].search([('name', 'in', TARGET_MODULES)])
        targets_pending = targets_records.filtered(lambda m: m.state != 'installed')

        sub('2. Plan de instalación resuelto')
        print('  Ya instalados (%d): %s' % (len(already_installed), already_installed.mapped('name')))
        print('  Se instalarán (%d): %s' % (len(to_install), to_install.mapped('name')))

        if not targets_pending:
            print('\n[OK] Todos los TARGET_MODULES (%s) ya están en estado "installed".' % TARGET_MODULES)
            if DRY_RUN:
                env.cr.rollback()
            else:
                env.cr.commit()
        elif DRY_RUN:
            sub('3. Simulación DRY-RUN completada')
            print('  Todo está listo y validado para instalar: %s' % to_install.mapped('name'))
            print('  Para ejecutar la instalación real desde el shell de Odoo.sh corré:')
            print('    cd ~/tmp/bs42_remito_proveedor && DRY_RUN=0 echo "exec(open(\'scripts/_lib.py\').read()); exec(open(\'scripts/03_instalar_modulos.py\').read())" | odoo-bin shell -d $PGDATABASE --no-http --log-level=info')
            env.cr.rollback()
            print('\n[ROLLBACK OK] DRY_RUN=True: No se escribió nada en la base de datos.')
        else:
            sub('3. Ejecutando instalación REAL (DRY_RUN=0)')
            dbname = env.cr.dbname
            # Persistimos primero el catálogo actualizado por update_list()
            env.cr.commit()
            print('  [COMMIT 1/2] Lista de aplicaciones actualizada en BD.')
            print('  Llamando button_immediate_install() sobre: %s ...' % targets_pending.mapped('name'))
            targets_pending.button_immediate_install()
            print('  button_immediate_install() finalizó.')

            # button_immediate_install recarga el Registry y cierra el cursor anterior; abrimos uno limpio para verificar
            reg = odoo.modules.registry.Registry(dbname)
            with reg.cursor() as cr2:
                env2 = odoo.api.Environment(cr2, odoo.SUPERUSER_ID, {})
                verif = env2['ir.module.module'].search([('name', 'in', visited)])
                print('\n  === VERIFICACIÓN POST-INSTALACIÓN EN BD ===')
                for vm in verif:
                    print('    - %-32s state=%-12s version=%s' % (vm.name, vm.state, vm.installed_version))
            print('\n  [IMPORTANTE] Ejecutá ahora `odoosh-restart` en el shell para recargar los workers web.')
__EOF_AUDIT__
cat > ~/tmp/bs42_remito_proveedor/scripts/04_configurar_circuito_remito.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 04 - Configuración de Recepciones (voucher_required) y limpieza visual de campo nativo
# POR DEFECTO CORRE EN DRY_RUN = True (simula los cambios y hace rollback).
# Para aplicar de verdad (luego de tener stock_voucher instalado): pasar DRY_RUN=0.

company = get_company()
h('04 - CONFIGURACIÓN DE REMITO DE PROVEEDOR EN RECEPCIONES (%s) [%s]' % (
    company.name, 'DRY-RUN' if DRY_RUN else 'APLICANDO CAMBIOS'
))
print('DRY_RUN                        : %s' % DRY_RUN)
print('Compañía                       : %s (id=%s)' % (company.name, company.id))
print('VOUCHER_REQUIRED en incoming   : %s' % VOUCHER_REQUIRED)
print('HIDE_NATIVE_GUIDE_NON_OUTGOING : %s' % HIDE_NATIVE_GUIDE_NON_OUTGOING)

sv_mod = env['ir.module.module'].search([('name', '=', 'stock_voucher')], limit=1)
sv_installed = bool(sv_mod and sv_mod.state == 'installed')
print('Estado de stock_voucher en BD  : %s' % (sv_mod.state if sv_mod else 'no registrado aún'))

incoming_types = env['stock.picking.type'].search([
    ('company_id', '=', company.id),
    ('code', '=', 'incoming'),
])

sub('1. Tipos de Operación de Recepción (incoming) encontrados: %d' % len(incoming_types))
for pt in incoming_types:
    print('  - [id=%s] %s (warehouse=%s)' % (pt.id, pt.display_name, pt.warehouse_id.display_name))
    if sv_installed and has_field('stock.picking.type', 'voucher_required'):
        old_vr = pt.voucher_required
        old_br = pt.book_required if has_field('stock.picking.type', 'book_required') else None
        vals = {'voucher_required': VOUCHER_REQUIRED}
        if has_field('stock.picking.type', 'book_required'):
            vals['book_required'] = False
        pt.write(vals)
        print('    -> voucher_required: %s -> %s | book_required: %s -> %s' % (
            old_vr, pt.voucher_required, old_br, getattr(pt, 'book_required', None)
        ))
    else:
        print('    -> (Pendiente instalar stock_voucher para habilitar campo voucher_required)')

sub('2. Verificación de protección en campo nativo l10n_ar_delivery_guide_number')
native_field = env['ir.model.fields'].search([
    ('model', '=', 'stock.picking'),
    ('name', '=', 'l10n_ar_delivery_guide_number'),
], limit=1)
if native_field:
    print('  ir.model.fields readonly actual = %s' % native_field.readonly)
    if not native_field.readonly:
        print('  !! Estaba en readonly=False en ir.model.fields; restaurando readonly=True para proteger salidas CAI.')
        safe(native_field.write, {'readonly': True})
else:
    print('  (No existe l10n_ar_delivery_guide_number)')

if HIDE_NATIVE_GUIDE_NON_OUTGOING and sv_installed:
    sub('3. Vista heredada para ocultar l10n_ar_delivery_guide_number fuera de outgoing')
    parent_view = env.ref('l10n_ar_stock.stock_picking_form_inherit_l10n_ar_stock', raise_if_not_found=False)
    if parent_view:
        view_name = 'beton.stock.picking.form.hide.native.guide.non.outgoing'
        arch = """<data>
    <xpath expr="//field[@name='l10n_ar_delivery_guide_number']" position="attributes">
        <attribute name="invisible">country_code != 'AR' or picking_type_code != 'outgoing'</attribute>
    </xpath>
</data>"""
        existing = env['ir.ui.view'].with_context(active_test=False).search([
            ('name', '=', view_name),
            ('model', '=', 'stock.picking'),
        ], limit=1)
        if existing:
            existing.write({'arch_db': arch, 'active': True, 'inherit_id': parent_view.id})
            print('  Vista actualizada: [id=%s] %s' % (existing.id, view_name))
        else:
            created = env['ir.ui.view'].create({
                'name': view_name,
                'model': 'stock.picking',
                'inherit_id': parent_view.id,
                'priority': 90,
                'arch_db': arch,
            })
            print('  Vista creada: [id=%s] %s (oculta Número de Remito nativo en Recepciones/Internas)' % (
                created.id, view_name
            ))
    else:
        print('  (No se encontró vista padre l10n_ar_stock.stock_picking_form_inherit_l10n_ar_stock)')
elif HIDE_NATIVE_GUIDE_NON_OUTGOING and not sv_installed:
    sub('3. Vista para ocultar campo nativo en Recepciones')
    print('  (Se creará recién cuando stock_voucher esté instalado, para no ocultar el campo antes de tiempo)')

if DRY_RUN:
    env.cr.rollback()
    print('\n[ROLLBACK OK] DRY_RUN=True: Simulación terminada sin guardar cambios.')
else:
    if not sv_installed:
        env.cr.rollback()
        print('\n[ROLLBACK] Como stock_voucher aún no está instalado, no se guardaron cambios de configuración.')
    else:
        env.cr.commit()
        print('\n[COMMIT OK] Configuración de Recepciones y protección visual aplicadas en BD.')
__EOF_AUDIT__
chmod +x ~/tmp/bs42_remito_proveedor/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/bs42_remito_proveedor:'; ls -R ~/tmp/bs42_remito_proveedor | head -50

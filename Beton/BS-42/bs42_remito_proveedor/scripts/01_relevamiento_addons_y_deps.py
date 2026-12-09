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

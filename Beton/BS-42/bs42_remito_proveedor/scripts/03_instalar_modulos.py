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

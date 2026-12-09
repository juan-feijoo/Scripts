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

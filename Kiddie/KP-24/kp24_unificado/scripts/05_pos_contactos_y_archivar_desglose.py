# -*- coding: utf-8 -*-
"""
================================================================================
05 - PUNTO DE VENTA, CONTACTOS, WEBSITE Y ARCHIVADO DE DESGLOSE (KP-24)
================================================================================
1. Reasigna a `Por Unidad (ARS)` cualquier contacto (`res.partner`) que apuntara
   directamente a `Desglose - Venta por Unidad (ARS)`.
2. Reporta (sin reasignar silenciosamente) si algún contacto o website apunta
   a `Lista de Precios en Dólares (USD)`.
3. Reapunta cualquier regla `base_pricelist_id` que apuntara a `Desglose` ->
   `Por Unidad (ARS)`.
4. Configura Punto de Venta (`pos.config`):
   - `use_pricelist = True`
   - Defecto `pricelist_id = Por Unidad (ARS)` si estaba vacío, en `Desglose` o en `Lista USD`.
   - Disponibles: `[Por Unidad (ARS), Por Bulto (ARS), Por Volumen (ARS)]` + otras
     listas ARS activas ya habilitadas, quitando `Desglose` y `Lista USD`
     (evita que el PdV/multi_pricelist aplique USD fijo sin convertir).
   - Protegido con `savepoint()` si hubiera una sesión abierta.
5. Archiva `Desglose - Venta por Unidad (ARS)` (`active = False`), preservando historial.
Soporta DRY_RUN=1 (rollback) y DRY_RUN=0 (commit).
"""

h('05 - PUNTO DE VENTA, CONTACTOS Y ARCHIVADO DE DESGLOSE (KP-24 UNIFICADO)')

DRY_RUN = get_dry_run()
sub('Modo de Ejecución: %s' % ('DRY-RUN (Rollback)' if DRY_RUN else 'PRODUCCIÓN (Commit)'))

company = get_company(env)
Pricelist = env['product.pricelist'].with_company(company).with_context(active_test=False)
Item = env['product.pricelist.item'].with_company(company).with_context(active_test=False)
Partner = env['res.partner'].with_company(company).with_context(active_test=False)

pls_map = resolve_kiddie_pricelists(env)
pl_unidad = pls_map['por_unidad'] or pls_map['publico_old']
pl_bulto = pls_map['por_bulto'] or pls_map['mayorista_old']
pl_volumen = pls_map['por_volumen']
pl_desglose = pls_map['desglose']
pl_usd = pls_map['dolares']

abort_pos = False
if not pl_unidad or not pl_bulto:
    print('[ERROR CRÍTICO] No se encontraron las listas Por Unidad / Público o Por Bulto / Mayorista.')
    abort_pos = True

if not abort_pos and not pl_volumen:
    if DRY_RUN and not get_shared_tx():
        pl_volumen = Pricelist.create({
            'name': NAME_POR_VOLUMEN,
            'currency_id': pl_unidad.currency_id.id,
            'company_id': company.id,
            'sequence': 3,
            'active': True,
        })
        print('  [SIMULACIÓN] Cabecera temporal en memoria "%s" (ID %s).' % (NAME_POR_VOLUMEN, pl_volumen.id))
    else:
        print('[ERROR CRÍTICO] No existe "%s". Ejecutar primero el script 04.' % NAME_POR_VOLUMEN)
        abort_pos = True

if not abort_pos:
    # -------------------------------------------------------------------------
    # 1. CONTACTOS (res.partner)
    # -------------------------------------------------------------------------
    sub('1. Revisión de Contactos (res.partner)')
    pl_field = get_partner_pricelist_field(env)
    if pl_desglose:
        p_desg = find_partners_with_pricelist(env, pl_desglose.id)
        if p_desg:
            p_desg.write({pl_field: pl_unidad.id})
            print('  [+] Reasignados %d contactos de Desglose -> %s (ID %s).' % (
                len(p_desg), pl_unidad.name, pl_unidad.id
            ))
        else:
            print('  [OK] Ningún contacto tenía asignada directamente la lista Desglose.')
    else:
        print('  [INFO] No existe lista Desglose.')

    if pl_usd:
        p_usd = find_partners_with_pricelist(env, pl_usd.id)
        if p_usd:
            print('  [AVISO] %d contactos tienen asignada directamente "%s" (revisar si deben pasar a Por Unidad/Bulto/Volumen ARS):' % (
                len(p_usd), pl_usd.name
            ))
            for pt in p_usd[:15]:
                print('    - [ID %s] %s' % (pt.id, pt.display_name))
        else:
            print('  [OK] Ningún contacto apunta directamente a "%s".' % pl_usd.name)

    # Revisar website en Lista USD
    if pl_usd:
        web_warn = []
        if has_field('product.pricelist', 'website_id') and pl_usd.website_id:
            web_warn.append('website_id=%s' % pl_usd.website_id.name)
        if has_field('product.pricelist', 'selectable') and pl_usd.selectable:
            web_warn.append('selectable=True')
        if web_warn:
            print('  [AVISO] "%s" está expuesta en eCommerce (%s). Conviene desactivarla en Website para que no se elija directo.' % (
                pl_usd.name, ', '.join(web_warn)
            ))

    # -------------------------------------------------------------------------
    # 2. REGLAS DEPENDIENTES DE DESGLOSE
    # -------------------------------------------------------------------------
    sub('2. Reglas Dependientes de Desglose (base_pricelist_id)')
    if pl_desglose and has_field('product.pricelist.item', 'base_pricelist_id'):
        deps = Item.search([('base', '=', 'pricelist'), ('base_pricelist_id', '=', pl_desglose.id)])
        if deps:
            deps.write({'base_pricelist_id': pl_unidad.id})
            print('  [+] Reapuntadas %d reglas dependientes -> %s.' % (len(deps), pl_unidad.name))
        else:
            print('  [OK] Ninguna otra lista usa Desglose como lista base.')

    # -------------------------------------------------------------------------
    # 3. CONFIGURACIÓN DE PUNTO DE VENTA (pos.config)
    # -------------------------------------------------------------------------
    sub('3. Configuración de Punto de Venta (pos.config)')
    pos_bloqueados_desglose = []
    if 'pos.config' in env:
        PosConfig = env['pos.config']
        configs = PosConfig.search(['|', ('company_id', '=', company.id), ('company_id', '=', False)])
        print('  Puntos de Venta a verificar: %d' % len(configs))

        # Excluir Desglose, Lista USD y otras listas USD extra del PdV
        exclude_ids = set()
        if pl_desglose:
            exclude_ids.add(pl_desglose.id)
        if pl_usd:
            exclude_ids.add(pl_usd.id)
        for ex_u in pls_map.get('dolares_extra', []):
            exclude_ids.add(ex_u.id)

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
                if not cfg.pricelist_id or cfg.pricelist_id.id in exclude_ids:
                    vals_pos['pricelist_id'] = pl_unidad.id
            if has_field('pos.config', 'available_pricelist_ids'):
                current_ids = list(cfg.available_pricelist_ids.ids)
                new_ids = list(target_pos_pls)
                for cid in current_ids:
                    if cid in exclude_ids or cid in new_ids:
                        continue
                    # No mantener listas USD o inactivas en el PdV
                    c_rec = Pricelist.browse(cid).exists()
                    if c_rec and c_rec.active and c_rec.currency_id.id == pl_unidad.currency_id.id:
                        new_ids.append(cid)
                if set(current_ids) != set(new_ids):
                    vals_pos['available_pricelist_ids'] = [(6, 0, new_ids)]

            if not vals_pos:
                print('  * [ID %s] %s -> Ya configurado correctamente.' % (cfg.id, cfg.name))
                continue

            try:
                with env.cr.savepoint():
                    cfg.write(vals_pos)
                print('  * [ID %s] %s -> Actualizado (Defecto: %s | Disponibles: %s).' % (
                    cfg.id, cfg.name,
                    cfg.pricelist_id.name if has_field('pos.config', 'pricelist_id') and cfg.pricelist_id else 'N/A',
                    cfg.available_pricelist_ids.mapped('name') if has_field('pos.config', 'available_pricelist_ids') else [],
                ))
            except Exception as e:
                sess_names = open_sessions.mapped('name') if open_sessions else []
                print('  [AVISO] No se pudo actualizar PdV "%s" (sesiones abiertas: %s): %s' % (
                    cfg.name, sess_names, e
                ))
                if pl_desglose and (
                    (has_field('pos.config', 'pricelist_id') and cfg.pricelist_id.id == pl_desglose.id)
                    or (has_field('pos.config', 'available_pricelist_ids') and pl_desglose.id in cfg.available_pricelist_ids.ids)
                ):
                    pos_bloqueados_desglose.append(cfg.name)
    else:
        print('  [INFO] point_of_sale no instalado.')

    # -------------------------------------------------------------------------
    # 4. ARCHIVAR "DESGLOSE - VENTA POR UNIDAD (ARS)"
    # -------------------------------------------------------------------------
    sub('4. Archivado de Lista Desglose')
    if not pl_desglose:
        print('  [INFO] No existe lista Desglose.')
    elif not pl_desglose.active:
        print('  [OK] [ID %s] "%s" ya está archivada (active=False).' % (pl_desglose.id, pl_desglose.name))
    elif pos_bloqueados_desglose:
        print('  [AVISO] Se pospone archivar Desglose por sesión abierta en PdV: %s' % pos_bloqueados_desglose)
    else:
        try:
            with env.cr.savepoint():
                pl_desglose.write({'active': False})
            print('  [OK] [ID %s] "%s" archivada (active=False, historial preservado).' % (
                pl_desglose.id, pl_desglose.name
            ))
        except Exception as e:
            print('  [AVISO] Odoo impidió archivar Desglose: %s' % e)

sub('Control Transaccional')
finish_tx(env, abort=abort_pos, label='(05_pos_contactos_y_archivar_desglose)')

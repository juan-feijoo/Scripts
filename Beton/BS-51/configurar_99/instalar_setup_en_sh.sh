#!/bin/bash
# Pegar en el Shell de Odoo.sh para instalar ~/tmp/configurar_99/setup_empresa_99.py
mkdir -p ~/tmp/configurar_99 && cd ~/tmp/configurar_99
cat > ~/tmp/configurar_99/setup_empresa_99.py <<'__EOF_SETUP__'
# -*- coding: utf-8 -*-
"""
BS-51 - Creación de compañía independiente '99' (replicando configuración de BETON SRL)
        + creación de usuario exclusivo para '99'
        + baja/archivo de diarios de comprobantes (CMP y CMPV) en BETON SRL.

MODO DE EJECUCIÓN (en `odoo-bin shell`):
  1) Simulación (NO guarda nada en BD, hace rollback al final + prueba E2E de venta/factura/cobro):
       DRY_RUN=1 exec(open('setup_empresa_99.py').read())
     (Por defecto DRY_RUN = True si no se indica nada.)

  2) Ejecución real (persiste cambios con env.cr.commit()):
       DRY_RUN=0 odoo-bin shell -d $PGDATABASE --no-http --log-level=warn < setup_empresa_99.py
"""
import json
import os
from odoo import Command

# ==============================================================================
# PARÁMETROS CONFIGURABLES
# ==============================================================================
# Por seguridad arranca en True. Pasar env var DRY_RUN=0 para confirmar commit.
DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')

SOURCE_COMPANY_NAME = 'BETON SRL'
NEW_COMPANY_NAME = '99'

# Diarios a configurar en '99'
NEW_SALE_JOURNAL_NAME = 'Comprobantes de ventas'
NEW_SALE_JOURNAL_CODE = 'CMPV'
NEW_CASH_JOURNAL_NAME = 'Efectivo'
NEW_CASH_JOURNAL_CODE = 'EFEC'

# Impuesto por defecto en ventas/compras para '99' (nombre exacto en account.tax, o None)
# Nota: al ser ventas en B no fiscales, si querés sin IVA por defecto podés cambiar a None o 'VAT 0%'
DEFAULT_SALE_TAX_NAME = 'VAT 21%'
DEFAULT_PURCHASE_TAX_NAME = 'VAT 21%'

# Usuario exclusivo para compañía '99'
CREATE_USER = True
NEW_USER_NAME = os.environ.get('NEW_USER_NAME', 'VENTAS 99')
NEW_USER_LOGIN = os.environ.get('NEW_USER_LOGIN', 'ventas99')
NEW_USER_PASSWORD = os.environ.get('NEW_USER_PASSWORD', 'Beton99!Cambiar')

# Diarios a quitar en BETON SRL (por código o nombre)
BETON_JOURNALS_TO_REMOVE_CODES = ('CMP', 'CMPV')
# Si un diario tiene 0 movimientos/pagos, intentar unlink(); si tiene movimientos, archiva (active=False)
UNLINK_EMPTY_JOURNALS = True
# Qué hacer si un diario a archivar en BETON SRL tiene asientos en borrador ('draft'):
#   'skip'   -> NO los toca, lista los borradores y omite archivar ese diario (sin romper el script)
#   'cancel' -> los pasa a 'cancel' (button_cancel) y archiva el diario (recomendado para no borrar historial)
#   'delete' -> los elimina (unlink) y archiva el diario (solo para pruebas/borradores descartables)
DRAFT_MOVES_ACTION = os.environ.get('DRAFT_MOVES_ACTION', 'skip').strip().lower()


def log(msg):
    print(msg)


def h(title):
    print('\n' + '=' * 90)
    print(title)
    print('=' * 90)


def get_source_company():
    comp = env['res.company'].search([('name', '=', SOURCE_COMPANY_NAME)], limit=1)
    if not comp:
        raise ValueError('No se encontró la compañía origen %r' % SOURCE_COMPANY_NAME)
    return comp


def copy_custom_accounts(beton, comp_99):
    """Replica cuentas contables de BETON SRL que no existan en comp_99 tras cargar ar_ri,
    excluyendo cuentas bancarias, tarjetas de crédito e inversiones específicas de BETON."""
    Account = env['account.account'].with_context(active_test=False)
    beton_accs = Account.with_company(beton).search([('company_ids', 'in', [beton.id])], order='code')
    existing_codes = set(
        Account.with_company(comp_99).search([('company_ids', 'in', [comp_99.id])]).mapped('code')
    )

    skip_prefixes = ('1.1.1.02.1', '1.1.1.02.008', '1.1.2.01.030')
    skip_names = ('banco ', 'tarjeta ', 'tci beton')

    created = 0
    for acc in beton_accs:
        code = acc.with_company(beton).code
        if not code or code in existing_codes:
            continue
        name_low = (acc.name or '').lower()
        if code.startswith(skip_prefixes) or any(sn in name_low for sn in skip_names):
            continue
        vals = {
            'name': acc.name,
            'code': code,
            'account_type': acc.account_type,
            'reconcile': acc.reconcile,
            'company_ids': [Command.set([comp_99.id])],
        }
        if 'active' in Account._fields:
            vals['active'] = acc.active
        if 'non_trade' in Account._fields:
            vals['non_trade'] = acc.non_trade
        Account.with_company(comp_99).create(vals)
        existing_codes.add(code)
        created += 1
    log('  Cuentas custom replicadas desde %s: %s' % (beton.name, created))


def map_account(beton, comp_99, beton_acc):
    if not beton_acc:
        return False
    code = beton_acc.with_company(beton).code
    acc = env['account.account'].with_company(comp_99).search([
        ('company_ids', 'in', [comp_99.id]),
        ('code', '=', code),
    ], limit=1)
    return acc.id if acc else False


def replicate_company_settings(beton, comp_99):
    """Copia parámetros operativos/contables de BETON SRL sin copiar identidad fiscal/dirección."""
    scalar_fields = [
        'account_price_include',
        'tax_calculation_rounding_method',
        'anglo_saxon_accounting',
        'inventory_valuation',
        'inventory_period',
        'cost_method',
        'annual_inventory_day',
        'annual_inventory_month',
        'fiscalyear_last_day',
        'fiscalyear_last_month',
        'quotation_validity_days',
        'portal_confirmation_sign',
        'portal_confirmation_pay',
        'autopost_bills',
        'use_payment_pro',
        'use_receiptbook',
        'l10n_ar_company_requires_vat',
    ]
    account_fields = [
        'income_account_id',
        'expense_account_id',
        'account_stock_valuation_id',
        'deferred_expense_account_id',
        'deferred_revenue_account_id',
        'expense_currency_exchange_account_id',
        'income_currency_exchange_account_id',
        'account_journal_suspense_account_id',
        'account_journal_early_pay_discount_gain_account_id',
        'account_journal_early_pay_discount_loss_account_id',
        'default_cash_difference_expense_account_id',
        'default_cash_difference_income_account_id',
        'l10n_ar_tax_base_account_id',
        'transfer_account_id',
        'account_default_pos_receivable_account_id',
    ]

    vals = {}
    b_ctx = beton.with_company(beton)
    for fname in scalar_fields:
        if fname in comp_99._fields:
            vals[fname] = b_ctx[fname]

    # En 99 no exigimos CUIT ni ambiente de producción AFIP
    if 'l10n_ar_company_requires_vat' in vals:
        vals['l10n_ar_company_requires_vat'] = False
    if 'l10n_ar_afip_ws_environment' in comp_99._fields:
        vals['l10n_ar_afip_ws_environment'] = 'testing'

    for fname in account_fields:
        if fname in comp_99._fields:
            mapped_id = map_account(beton, comp_99, b_ctx[fname])
            if mapped_id:
                vals[fname] = mapped_id

    # Impuestos por defecto
    Tax = env['account.tax'].with_company(comp_99)
    if DEFAULT_SALE_TAX_NAME:
        stax = Tax.search([('company_id', '=', comp_99.id), ('type_tax_use', '=', 'sale'), ('name', '=', DEFAULT_SALE_TAX_NAME)], limit=1)
        if stax:
            vals['account_sale_tax_id'] = stax.id
    else:
        vals['account_sale_tax_id'] = False

    if DEFAULT_PURCHASE_TAX_NAME:
        ptax = Tax.search([('company_id', '=', comp_99.id), ('type_tax_use', '=', 'purchase'), ('name', '=', DEFAULT_PURCHASE_TAX_NAME)], limit=1)
        if ptax:
            vals['account_purchase_tax_id'] = ptax.id
    else:
        vals['account_purchase_tax_id'] = False

    comp_99.with_company(comp_99).write(vals)
    log('  Parámetros contables/operativos replicados (%s campos).' % len(vals))


def replicate_ir_defaults(beton, comp_99):
    """Replica ir.default de BETON SRL hacia comp_99 (mapeando cuentas y diario de inventario)."""
    IrDefault = env['ir.default']
    beton_defs = IrDefault.search([('company_id', '=', beton.id), ('user_id', '=', False)])
    stj_99 = env['account.journal'].search([
        ('company_id', '=', comp_99.id), ('type', '=', 'general'), ('code', '=', 'STJ')
    ], limit=1)

    copied = 0
    for d in beton_defs:
        field_key = '%s.%s' % (d.field_id.model, d.field_id.name)
        existing = IrDefault.search([
            ('field_id', '=', d.field_id.id),
            ('company_id', '=', comp_99.id),
            ('user_id', '=', False),
        ], limit=1)
        if existing:
            continue

        raw_val = json.loads(d.json_value)
        new_val = raw_val

        # Mapear referencias por compañía
        if d.field_id.ttype == 'many2one' and isinstance(raw_val, int):
            rel = d.field_id.relation
            if rel == 'account.account':
                src_acc = env['account.account'].browse(raw_val)
                new_val = map_account(beton, comp_99, src_acc)
                if not new_val:
                    continue
            elif rel == 'account.journal':
                new_val = stj_99.id if stj_99 else False
                if not new_val:
                    continue
            elif rel == 'stock.location':
                # Las ubicaciones virtuales de inventario/producción suelen ser globales o crearse por compañía
                src_loc = env['stock.location'].browse(raw_val)
                if src_loc.company_id == beton:
                    loc_99 = env['stock.location'].search([
                        ('company_id', '=', comp_99.id), ('usage', '=', src_loc.usage)
                    ], limit=1)
                    if not loc_99:
                        continue
                    new_val = loc_99.id

        IrDefault.set(d.field_id.model, d.field_id.name, new_val, company_id=comp_99.id)
        copied += 1
    log('  ir.default replicados para %s: %s' % (comp_99.name, copied))


def configure_journals_99(beton, comp_99):
    """Deja en comp_99 únicamente:
       - Diario de ventas: 'Comprobantes de ventas' (CMPV, l10n_latam_use_documents=False, sin AFIP)
       - Diario de pagos: 'Efectivo' (EFEC, type='cash', solo pago manual)
       - Diarios técnicos 'general' necesarios para contabilidad/stock
       Archiva todos los diarios de banco, tarjeta, cheques, pagos múltiples y compras.
    """
    Journal = env['account.journal'].with_context(active_test=False).with_company(comp_99)
    journals = Journal.search([('company_id', '=', comp_99.id)], order='id')

    sale_income_acc = map_account(beton, comp_99, beton.with_company(beton).income_account_id)
    cash_acc = map_account(beton, comp_99, env['account.account'].with_company(beton).search([
        ('company_ids', 'in', [beton.id]), ('code', '=', '1.1.1.01.101')
    ], limit=1))

    # 1) Diario de ventas (Comprobantes no fiscales, sin documentos AFIP)
    sale_journals = journals.filtered(lambda j: j.type == 'sale')
    target_sale = sale_journals.filtered(lambda j: j.code == NEW_SALE_JOURNAL_CODE)[:1] or sale_journals[:1]
    sale_vals = {
        'name': NEW_SALE_JOURNAL_NAME,
        'code': NEW_SALE_JOURNAL_CODE,
        'type': 'sale',
        'company_id': comp_99.id,
        'active': True,
    }
    if sale_income_acc:
        sale_vals['default_account_id'] = sale_income_acc
    if 'l10n_latam_use_documents' in Journal._fields:
        sale_vals['l10n_latam_use_documents'] = False
    if 'l10n_ar_afip_pos_number' in Journal._fields:
        sale_vals['l10n_ar_afip_pos_number'] = 0
    if 'l10n_ar_afip_pos_system' in Journal._fields:
        sale_vals['l10n_ar_afip_pos_system'] = False
    if 'l10n_ar_afip_ws' in Journal._fields:
        sale_vals['l10n_ar_afip_ws'] = False
    if 'l10n_ar_is_pos' in Journal._fields:
        sale_vals['l10n_ar_is_pos'] = False

    if target_sale:
        target_sale.write(sale_vals)
    else:
        target_sale = Journal.create(sale_vals)
    (sale_journals - target_sale).write({'active': False})
    log('  Diario ventas 99: [id=%s] %s (%s) use_docs=%s' % (
        target_sale.id, target_sale.name, target_sale.code,
        getattr(target_sale, 'l10n_latam_use_documents', 'N/A')
    ))

    # 2) Diario de efectivo (único diario de pagos)
    # Excluimos cheques de terceros y pagos múltiples auto-creados por l10n_ar_payment_bundle / l10n_latam_check
    cash_journals = journals.filtered(lambda j: j.type == 'cash')
    non_cash_names = ('third party', 'cheques', 'multiple payment', 'pagos múltiples', 'rejected')
    pure_cash = cash_journals.filtered(
        lambda j: not any(k in (j.name or '').lower() for k in non_cash_names)
    )
    target_cash = (
        cash_journals.filtered(lambda j: j.code == NEW_CASH_JOURNAL_CODE)[:1]
        or pure_cash[:1]
    )
    cash_vals = {
        'name': NEW_CASH_JOURNAL_NAME,
        'code': NEW_CASH_JOURNAL_CODE,
        'type': 'cash',
        'company_id': comp_99.id,
        'active': True,
    }
    if cash_acc:
        cash_vals['default_account_id'] = cash_acc
    if 'l10n_latam_use_documents' in Journal._fields:
        cash_vals['l10n_latam_use_documents'] = False

    if target_cash:
        target_cash.write(cash_vals)
    else:
        target_cash = Journal.create(cash_vals)

    # Asegurar líneas de método de pago manual apuntando a la cuenta de caja
    eff_cash_acc = target_cash.default_account_id
    pm_in = env.ref('account.account_payment_method_manual_in', raise_if_not_found=False)
    pm_out = env.ref('account.account_payment_method_manual_out', raise_if_not_found=False)
    for field_name, pm in (('inbound_payment_method_line_ids', pm_in), ('outbound_payment_method_line_ids', pm_out)):
        lines = target_cash[field_name]
        manual_lines = lines.filtered(lambda l: not pm or l.payment_method_id == pm)[:1]
        other_lines = lines - manual_lines
        if other_lines:
            other_lines.unlink()
        if manual_lines and eff_cash_acc:
            manual_lines.write({'name': 'Pago manual', 'payment_account_id': eff_cash_acc.id})
        elif not manual_lines and pm and eff_cash_acc:
            target_cash.write({
                field_name: [Command.create({
                    'name': 'Pago manual',
                    'payment_method_id': pm.id,
                    'payment_account_id': eff_cash_acc.id,
                })]
            })

    extra_cash = cash_journals - target_cash
    if extra_cash:
        extra_cash.write({'active': False})
        log('  Diarios cash/cheques/pagos múltiples archivados en 99 (%s): %s' % (
            len(extra_cash), extra_cash.mapped('name')
        ))
    log('  Diario efectivo 99: [id=%s] %s (%s) cuenta=%s' % (
        target_cash.id, target_cash.name, target_cash.code,
        target_cash.default_account_id.display_name
    ))

    # 3) Archivar TODOS los diarios bank, credit y purchase en 99
    to_archive = journals.filtered(lambda j: j.type in ('bank', 'credit', 'purchase'))
    if to_archive:
        to_archive.write({'active': False})
        log('  Diarios archivados en 99 (%s): %s' % (len(to_archive), to_archive.mapped('name')))

    # 4) Verificar talonario de recibo si use_receiptbook está activo
    if getattr(comp_99, 'use_receiptbook', False) and 'account.payment.receiptbook' in env:
        Receiptbook = env['account.payment.receiptbook'].with_context(active_test=False)
        rb_99 = Receiptbook.search([('company_id', '=', comp_99.id), ('partner_type', '=', 'customer')])
        if not rb_99:
            rb_beton = Receiptbook.search([('company_id', '=', beton.id), ('partner_type', '=', 'customer')], limit=1)
            if rb_beton:
                seq = env['ir.sequence'].create({
                    'name': '%s - %s' % (rb_beton.name, comp_99.name),
                    'code': rb_beton.sequence_id.code if rb_beton.sequence_id else 'account.payment.receiptbook',
                    'prefix': rb_beton.sequence_id.prefix if rb_beton.sequence_id else '00099-',
                    'padding': rb_beton.sequence_id.padding if rb_beton.sequence_id else 8,
                    'number_next': 1,
                    'company_id': comp_99.id,
                })
                Receiptbook.create({
                    'name': rb_beton.name,
                    'partner_type': 'customer',
                    'document_type_id': rb_beton.document_type_id.id,
                    'sequence_id': seq.id,
                    'company_id': comp_99.id,
                    'active': True,
                })
                log('  Talonario de recibo replicado para 99: %s' % rb_beton.name)

    return target_sale, target_cash


def replicate_pricelists_and_terms(beton, comp_99):
    """Replica listas de precios e ítems de BETON SRL y plazos de pago específicos."""
    Pricelist = env['product.pricelist'].with_context(active_test=False)
    beton_pls = Pricelist.search([('company_id', '=', beton.id), ('active', '=', True)], order='sequence, id')

    # Archivar lista vacía auto-creada en comp_99 si no coincide
    for bpl in beton_pls:
        pl_99 = Pricelist.search([('company_id', '=', comp_99.id), ('name', '=', bpl.name)], limit=1)
        if not pl_99:
            pl_99 = Pricelist.create({
                'name': bpl.name,
                'company_id': comp_99.id,
                'currency_id': bpl.currency_id.id,
                'sequence': bpl.sequence,
                'active': True,
            })
        # Replicar ítems si pl_99 no tiene ítems aún
        if not pl_99.item_ids and bpl.item_ids:
            for it in bpl.item_ids:
                it.copy({'pricelist_id': pl_99.id, 'company_id': comp_99.id})
        log('  Lista de precios replicada en 99: [id=%s] %s (%s ítems)' % (pl_99.id, pl_99.name, len(pl_99.item_ids)))

    # Archivar listas vacías sobrantes en 99 (ej. 'Predeterminado' si Default fue copiada)
    if beton_pls:
        extra_pls = Pricelist.search([
            ('company_id', '=', comp_99.id),
            ('name', 'not in', beton_pls.mapped('name')),
        ])
        extra_empty = extra_pls.filtered(lambda p: not p.item_ids)
        if extra_empty:
            extra_empty.write({'active': False})

    # Plazos de pago propios de BETON SRL
    PT = env['account.payment.term'].with_context(active_test=False)
    for bpt in PT.search([('company_id', '=', beton.id), ('active', '=', True)]):
        exists = PT.search([('company_id', '=', comp_99.id), ('name', '=', bpt.name)], limit=1)
        if not exists:
            bpt.copy({'company_id': comp_99.id})
            log('  Plazo de pago replicado en 99: %s' % bpt.name)


def configure_warehouse_99(comp_99):
    if 'stock.warehouse' not in env:
        return
    wh = env['stock.warehouse'].with_context(active_test=False).search([('company_id', '=', comp_99.id)], limit=1)
    if wh:
        wh.write({'name': '99', 'code': '99', 'active': True})
        log('  Almacén en 99 actualizado: [id=%s] %s (code=%s)' % (wh.id, wh.name, wh.code))
    else:
        wh = env['stock.warehouse'].with_company(comp_99).create({
            'name': '99',
            'code': '99',
            'company_id': comp_99.id,
        })
        log('  Almacén en 99 creado: [id=%s] %s (code=%s)' % (wh.id, wh.name, wh.code))


def configure_users_99(beton, comp_99):
    Users = env['res.users'].with_context(active_test=False)
    admin = env.ref('base.user_admin', raise_if_not_found=False) or Users.search([('login', '=', 'admin')], limit=1)
    if admin and comp_99 not in admin.company_ids:
        admin.write({'company_ids': [Command.link(comp_99.id)]})
    log('  Admin (%s) habilitado para compañía 99.' % (admin.login if admin else 'N/A'))

    # Asegurar que ningún otro usuario existente de BETON vea la compañía 99
    other_users = Users.search([('share', '=', False), ('id', '!=', admin.id if admin else 0)])
    for u in other_users:
        if comp_99 in u.company_ids and u.login != NEW_USER_LOGIN:
            u.write({'company_ids': [Command.unlink(comp_99.id)]})

    if not CREATE_USER:
        return None

    grp_field = 'group_ids' if 'group_ids' in Users._fields else 'groups_id'
    wanted_xmlids = [
        'base.group_user',
        'sales_team.group_sale_salesman_all_leads',
        'account.group_account_basic',
        'stock.group_stock_user',
        'mrp.group_mrp_user',
    ]
    grp_ids = []
    for xid in wanted_xmlids:
        g = env.ref(xid, raise_if_not_found=False)
        if g:
            grp_ids.append(g.id)

    user_99 = Users.search([('login', '=', NEW_USER_LOGIN)], limit=1)
    if not user_99:
        user_99 = Users.create({
            'name': NEW_USER_NAME,
            'login': NEW_USER_LOGIN,
            'password': NEW_USER_PASSWORD,
            'company_id': comp_99.id,
            'company_ids': [Command.set([comp_99.id])],
            grp_field: [Command.set(grp_ids)],
        })
        log('  Usuario exclusivo creado: [id=%s] login=%s | compañías=%s' % (
            user_99.id, user_99.login, user_99.company_ids.mapped('name')
        ))
    else:
        user_99.write({
            'company_id': comp_99.id,
            'company_ids': [Command.set([comp_99.id])],
            grp_field: [Command.link(gid) for gid in grp_ids],
        })
        log('  Usuario exclusivo actualizado: [id=%s] login=%s | compañías=%s' % (
            user_99.id, user_99.login, user_99.company_ids.mapped('name')
        ))
    return user_99


def remove_beton_comprobante_journals(beton):
    Journal = env['account.journal'].with_context(active_test=False)
    targets = Journal.search([
        ('company_id', '=', beton.id),
        '|',
        ('code', 'in', list(BETON_JOURNALS_TO_REMOVE_CODES)),
        ('name', 'ilike', 'Comprobantes'),
    ])
    if not targets:
        log('  No se encontraron diarios de Comprobantes en %s.' % beton.name)
        return

    for j in targets:
        moves_cnt = env['account.move'].with_context(active_test=False).search_count([('journal_id', '=', j.id)])
        pay_cnt = env['account.payment'].with_context(active_test=False).search_count([('journal_id', '=', j.id)]) if 'account.payment' in env else 0
        drafts = env['account.move'].with_context(active_test=False).search([
            ('journal_id', '=', j.id), ('state', '=', 'draft')
        ], order='id')
        draft_cnt = len(drafts)

        if moves_cnt == 0 and pay_cnt == 0 and UNLINK_EMPTY_JOURNALS:
            name = j.name
            j.unlink()
            log('  BETON SRL -> Diario ELIMINADO (0 movimientos): %s' % name)
            continue

        if draft_cnt:
            log('  BETON SRL -> Diario [id=%s] %s (%s) tiene %s asiento(s) en BORRADOR (DRAFT_MOVES_ACTION=%s):' % (
                j.id, j.name, j.code, draft_cnt, DRAFT_MOVES_ACTION
            ))
            for dm in drafts:
                log('      - [id=%s] name=%r type=%s date=%s partner=%s total=%s' % (
                    dm.id, dm.name, dm.move_type, dm.date, dm.partner_id.name, dm.amount_total
                ))
            if DRAFT_MOVES_ACTION == 'cancel':
                drafts.button_cancel()
                log('      -> Borradores cancelados OK.')
            elif DRAFT_MOVES_ACTION == 'delete':
                drafts.unlink()
                log('      -> Borradores eliminados OK.')
            else:
                log('      -> OMITIDO archivo de [id=%s] %s (correr con DRAFT_MOVES_ACTION=cancel o delete, o resolver en UI).' % (j.id, j.name))
                continue

        if not j.active:
            log('  BETON SRL -> Diario ya estaba ARCHIVADO: [id=%s] %s (%s)' % (j.id, j.name, j.code))
            continue

        j.write({'active': False})
        log('  BETON SRL -> Diario ARCHIVADO (moves=%s, drafts=0, payments=%s): [id=%s] %s (%s)' % (
            moves_cnt, pay_cnt, j.id, j.name, j.code
        ))


def dry_run_smoke_test(comp_99, sale_j, cash_j, user_99):
    """Prueba E2E en modo simulación (luego se hace rollback):
       emite factura no fiscal y registra cobro en efectivo usando el usuario de 99."""
    h('PRUEBA FUNCIONAL E2E (SOLO EN DRY_RUN)')
    actor = user_99 or env.user
    u_env = env(user=actor, su=False, context={**env.context, 'allowed_company_ids': [comp_99.id]})
    partner = u_env['res.partner'].search(['|', ('company_id', '=', False), ('company_id', '=', comp_99.id)], limit=1)
    product = u_env['product.product'].search([('sale_ok', '=', True), '|', ('company_id', '=', False), ('company_id', '=', comp_99.id)], limit=1)

    visible_pay_journals = u_env['account.journal'].search([
        ('company_id', '=', comp_99.id), ('type', 'in', ('bank', 'cash', 'credit'))
    ])
    log('  Diarios de pago visibles en 99 como %s: %s' % (actor.login, visible_pay_journals.mapped(lambda j: (j.name, j.type))))
    assert visible_pay_journals.ids == cash_j.ids, 'Se esperaban solo diarios de efectivo en 99, encontrados: %s' % visible_pay_journals.mapped('name')

    # Probar lista de precios + orden de venta
    pl_99 = u_env['product.pricelist'].search([('company_id', '=', comp_99.id), ('active', '=', True)], limit=1)
    if pl_99:
        so = u_env['sale.order'].with_company(comp_99).create({
            'company_id': comp_99.id,
            'partner_id': partner.id,
            'pricelist_id': pl_99.id,
            'order_line': [Command.create({
                'product_id': product.id if product else False,
                'name': 'Prueba SO en 99',
                'product_uom_qty': 1,
                'price_unit': 1000.0,
            })],
        })
        so.action_confirm()
        log('  Orden de venta confirmada OK: %s | almacén=%s | tarifa=%s' % (
            so.name, so.warehouse_id.name, so.pricelist_id.name
        ))

    inv = u_env['account.move'].with_company(comp_99).create({
        'move_type': 'out_invoice',
        'company_id': comp_99.id,
        'journal_id': sale_j.id,
        'partner_id': partner.id,
        'invoice_line_ids': [Command.create({
            'product_id': product.id if product else False,
            'name': 'Prueba venta en B',
            'quantity': 1,
            'price_unit': 1000.0,
        })],
    })
    inv.action_post()
    log('  Factura no fiscal posteada OK: [id=%s] name=%r state=%s total=%s' % (
        inv.id, inv.name, inv.state, inv.amount_total
    ))

    reg = u_env['account.payment.register'].with_context(
        active_model='account.move', active_ids=inv.ids, allowed_company_ids=[comp_99.id]
    ).create({'journal_id': cash_j.id})
    if hasattr(reg, 'available_journal_ids'):
        log('  Payment register available_journal_ids: %s' % reg.available_journal_ids.mapped('name'))
    payments = reg._create_payments()
    log('  Pago en Efectivo registrado OK: %s | estado factura=%s' % (
        payments.mapped('name'), inv.payment_state
    ))


def print_summary(beton, comp_99):
    h('RESUMEN DE ESTADO FINAL (%s)' % ('SIMULADO - ANTES DE ROLLBACK' if DRY_RUN else 'APLICADO'))
    log('Compañía 99: [id=%s] name=%r parent_id=%s chart=%s' % (
        comp_99.id, comp_99.name, comp_99.parent_id, getattr(comp_99, 'chart_template', 'N/A')
    ))
    j99 = env['account.journal'].search([('company_id', '=', comp_99.id)], order='type, id')
    log('Diarios ACTIVOS en 99 (%s):' % len(j99))
    for j in j99:
        log('  - [id=%s] %-28s code=%-6s type=%-8s use_docs=%s' % (
            j.id, j.name, j.code, j.type, getattr(j, 'l10n_latam_use_documents', 'N/A')
        ))
    j_beton_cmp = env['account.journal'].search([
        ('company_id', '=', beton.id),
        '|', ('code', 'in', list(BETON_JOURNALS_TO_REMOVE_CODES)), ('name', 'ilike', 'Comprobantes'),
    ])
    log('Diarios Comprobantes aún ACTIVOS en %s: %s' % (beton.name, j_beton_cmp.mapped('name')))
    pls = env['product.pricelist'].search([('company_id', '=', comp_99.id)], order='id')
    log('Listas de precios ACTIVAS en 99: %s' % [(p.name, len(p.item_ids)) for p in pls])
    if 'stock.warehouse' in env:
        whs = env['stock.warehouse'].search([('company_id', '=', comp_99.id)], order='id')
        log('Almacenes ACTIVOS en 99: %s' % [(w.id, w.name, w.code) for w in whs])
    u_99_list = env['res.users'].search([('share', '=', False), ('company_ids', 'in', [comp_99.id])])
    log('Usuarios con acceso a 99: %s' % [(u.login, u.company_ids.mapped('name')) for u in u_99_list])


# ==============================================================================
# EJECUCIÓN PRINCIPAL
# ==============================================================================
h('BS-51 | CONFIGURACIÓN COMPAÑÍA 99 + LIMPIEZA BETON SRL | DRY_RUN=%s' % DRY_RUN)

beton = get_source_company()
log('Compañía origen: [id=%s] %s' % (beton.id, beton.name))

comp_99 = env['res.company'].with_context(active_test=False).search([
    ('name', '=', NEW_COMPANY_NAME),
    ('parent_id', '=', False),
], limit=1)

if not comp_99:
    comp_99 = env['res.company'].create({
        'name': NEW_COMPANY_NAME,
        'parent_id': False,
        'country_id': beton.country_id.id,
        'currency_id': beton.currency_id.id,
        'l10n_ar_afip_responsibility_type_id': beton.l10n_ar_afip_responsibility_type_id.id,
    })
    log('Compañía creada: [id=%s] %s (parent_id=%s)' % (comp_99.id, comp_99.name, comp_99.parent_id))
else:
    log('Compañía ya existente: [id=%s] %s (parent_id=%s)' % (comp_99.id, comp_99.name, comp_99.parent_id))

# Habilitar admin antes de operar con_company(comp_99)
admin_u = env.ref('base.user_admin', raise_if_not_found=False)
if admin_u and comp_99 not in admin_u.company_ids:
    admin_u.write({'company_ids': [Command.link(comp_99.id)]})

# Cargar plan de cuentas ar_ri si la compañía aún no tiene cuentas
if not env['account.account'].with_context(active_test=False).search([('company_ids', 'in', [comp_99.id])], limit=1):
    env['account.chart.template'].try_loading('ar_ri', company=comp_99, install_demo=False)
    log('  Plan de cuentas ar_ri cargado en %s.' % comp_99.name)

copy_custom_accounts(beton, comp_99)
replicate_company_settings(beton, comp_99)
replicate_ir_defaults(beton, comp_99)
sale_j, cash_j = configure_journals_99(beton, comp_99)
replicate_pricelists_and_terms(beton, comp_99)
configure_warehouse_99(comp_99)
user_99 = configure_users_99(beton, comp_99)
remove_beton_comprobante_journals(beton)
print_summary(beton, comp_99)

if DRY_RUN:
    dry_run_smoke_test(comp_99, sale_j, cash_j, user_99)
    env.cr.rollback()
    h('FINALIZADO EN MODO DRY_RUN -> ROLLBACK EJECUTADO (SIN CAMBIOS EN BD)')
else:
    env.registry.clear_cache()
    env.cr.commit()
    h('FINALIZADO CON DRY_RUN=False -> CAMBIOS GUARDADOS EN BD (COMMIT)')
    log('IMPORTANTE (Odoo.sh): reiniciar workers HTTP (ej. `odoosh-restart http`) para evitar KeyError en caché de compañías.')
__EOF_SETUP__
sed -i 's/\r$//' ~/tmp/configurar_99/setup_empresa_99.py
md5sum ~/tmp/configurar_99/setup_empresa_99.py

# -*- coding: utf-8 -*-
# Ejecutar en Odoo.sh: odoo-bin shell -d <tu_db>

DRY_RUN = False
DEACTIVATE_MANUAL_VIEW_1954 = False  # Cambiar a True al pasar DRY_RUN = False si querés desactivar la vista manual [ID:1954]

ARCH_HEADER = """<t t-name="dimat.invoice_custom_header">
    <style>
        .dimat-hdr-wrap {
            font-family: Arial, Helvetica, sans-serif;
            font-size: 10px;
            color: #000;
            padding: 4mm 10mm 0 10mm;
            width: 100%;
            box-sizing: border-box;
        }
        .dimat-hdr-table {
            width: 100%;
            border-collapse: collapse;
            table-layout: fixed;
        }
        .dimat-hdr-table td {
            vertical-align: top;
            padding: 0;
        }
        .dimat-letter-box {
            width: 68px;
            margin: 0 auto;
            border: 1.5px solid #000;
            background-color: #e6e6e6;
            text-align: center;
            padding: 4px 2px 5px 2px;
        }
        .dimat-letter-char {
            font-size: 28px;
            font-weight: bold;
            line-height: 30px;
        }
        .dimat-letter-code {
            font-size: 9px;
            font-weight: bold;
            margin-top: 2px;
        }
        .dimat-doc-title {
            font-size: 19px;
            font-weight: bold;
            letter-spacing: 0.5px;
            margin-bottom: 4px;
        }
        .dimat-fiscal-box {
            border: 1px solid #555;
            background-color: #efefef;
            padding: 4px 8px;
            margin-top: 4px;
            font-size: 10.5px;
            line-height: 1.35;
        }
        .dimat-hdr-divider {
            border-top: 2.5px solid #222;
            margin-top: 5px;
        }
    </style>
    <t t-set="ha" t-value="header_address or o.company_id.partner_id"/>
    <t t-set="ha_comm" t-value="ha.commercial_partner_id"/>
    <t t-set="doc_type_es" t-value="o.l10n_latam_document_type_id.with_context(lang='es_AR')"/>
    <t t-set="doc_title" t-value="(doc_type_es.report_name or 'FACTURA').upper()"/>
    <t t-set="doc_code_num" t-value="o.l10n_latam_document_type_id.code or ''"/>
    <t t-set="doc_cod_str" t-value="('COD. %03d' % int(doc_code_num)) if doc_code_num.isdigit() else doc_code_num"/>
    <t t-set="comp_phone" t-value="ha.phone or o.company_id.phone"/>
    <t t-set="comp_email" t-value="ha.email or o.company_id.email"/>
    <t t-set="comp_iibb" t-value="('Exento' if ha_comm.l10n_ar_gross_income_type == 'exempt' else ha_comm.l10n_ar_gross_income_number) or ('Exento' if o.company_id.l10n_ar_gross_income_type == 'exempt' else o.company_id.l10n_ar_gross_income_number)"/>
    <t t-set="comp_start" t-value="ha_comm.start_date or o.company_id.l10n_ar_afip_start_date"/>
    <t t-set="comp_cuit" t-value="ha.l10n_ar_formatted_vat or o.company_id.partner_id.l10n_ar_formatted_vat"/>
    <t t-set="comp_iva" t-value="ha.l10n_ar_afip_responsibility_type_id.name or o.company_id.l10n_ar_afip_responsibility_type_id.name"/>

    <div class="dimat-hdr-wrap">
        <table class="dimat-hdr-table">
            <tr>
                <!-- Columna Izquierda: Logo y Dirección Emisor -->
                <td style="width: 42%; padding-right: 6px;">
                    <t t-if="not pre_printed_report">
                        <div style="min-height: 44px; margin-bottom: 3px;">
                            <img t-if="o.company_id.logo" t-att-src="image_data_uri(o.company_id.logo)" style="max-height: 44px; max-width: 190px;" alt="Logo"/>
                        </div>
                        <div style="font-size: 9.5px; line-height: 1.3;">
                            <div>
                                <span t-out="', '.join([x for x in [ha.street, ha.street2] if x])"/>
                                <t t-if="ha.zip"> (<span t-out="ha.zip"/>)</t>
                                <t t-if="ha.city"> <span t-out="ha.city"/></t>
                            </div>
                            <div t-if="ha.state_id">Pcia. de <span t-out="ha.state_id.name"/></div>
                            <div t-if="comp_phone">Tel.: <span t-out="comp_phone"/></div>
                            <div t-if="comp_email">Email: <span t-out="comp_email"/></div>
                        </div>
                        <div style="font-size: 11px; font-weight: bold; margin-top: 5px;" t-if="comp_iva">
                            <span t-out="comp_iva"/>
                        </div>
                    </t>
                </td>

                <!-- Columna Central: Letra y Código -->
                <td style="width: 14%; text-align: center;">
                    <div class="dimat-letter-box" t-if="not pre_printed_report">
                        <div class="dimat-letter-char" t-out="document_letter or ' '"/>
                        <div class="dimat-letter-code" t-out="doc_cod_str"/>
                    </div>
                </td>

                <!-- Columna Derecha: Tipo, Número, Copia, Fechas, CUIT/IIBB -->
                <td style="width: 44%; padding-left: 10px;">
                    <t t-if="not pre_printed_report">
                        <div class="dimat-doc-title" t-out="doc_title"/>
                        <table style="width: 100%; border-collapse: collapse; font-size: 11px; margin-bottom: 4px;">
                            <tr>
                                <td style="width: 68%; font-weight: bold;">
                                    N°&#160;&#160;<span t-out="report_number or o.name"/>
                                </td>
                                <td style="width: 32%; text-align: right; font-weight: bold; text-transform: uppercase;">
                                    <span t-out="copy_type or 'ORIGINAL'"/>
                                </td>
                            </tr>
                        </table>
                        <table style="width: 100%; border-collapse: collapse; font-size: 10.5px;">
                            <tr>
                                <td style="width: 55%;">
                                    <strong>Fecha:</strong>
                                    <span t-if="report_date" t-out="report_date" t-options="{'widget': 'date', 'format': 'dd/MM/yyyy'}"/>
                                </td>
                                <td style="width: 45%;">
                                    <strong>Vto.:</strong>
                                    <span t-if="o.invoice_date_due" t-field="o.invoice_date_due" t-options="{'widget': 'date', 'format': 'dd/MM/yyyy'}"/>
                                </td>
                            </tr>
                        </table>
                        <div class="dimat-fiscal-box">
                            <div><strong>CUIT:</strong> <span t-out="comp_cuit"/></div>
                            <div><strong>Ing. Brutos C.M.:</strong> <span t-out="comp_iibb or ''"/></div>
                            <div>
                                <strong>Inicio de actividades:</strong>
                                <span t-if="comp_start" t-out="comp_start" t-options="{'widget': 'date', 'format': 'dd/MM/yyyy'}"/>
                            </div>
                        </div>
                    </t>
                </td>
            </tr>
        </table>
        <div class="dimat-hdr-divider"/>
    </div>
</t>"""

ARCH_BODY = """<data inherit_id="l10n_ar.report_invoice_document">
    <xpath expr="//t[@t-set='custom_header']" position="replace">
        <t t-set="custom_header" t-value="'dimat.invoice_custom_header'"/>
    </xpath>

    <xpath expr="//t[@t-set='custom_footer']" position="replace">
        <t t-set="custom_footer">
            <div style="padding: 0 10mm; font-family: Arial, Helvetica, sans-serif; font-size: 8.5px; color: #555; text-align: right;" t-if="report_type == 'pdf'">
                Página <span class="page"/> / <span class="topage"/>
            </div>
        </t>
    </xpath>

    <xpath expr="//div[hasclass('page')]" position="replace">
        <div class="page dimat-page">
            <style>
                .o_footer_content.border-top {
                    border-top: none !important;
                }
                .dimat-page {
                    font-family: Arial, Helvetica, sans-serif;
                    font-size: 9.5px;
                    color: #000;
                    padding: 0 10mm 4mm 10mm;
                    position: relative;
                    background: transparent;
                }
                .dimat-watermark {
                    position: fixed;
                    top: 43%;
                    left: 24%;
                    width: 52%;
                    text-align: center;
                    opacity: 0.13;
                    z-index: -10;
                    pointer-events: none;
                }
                .dimat-client-box {
                    border: 1.2px solid #000;
                    width: 100%;
                    border-collapse: collapse;
                    margin-bottom: 7px;
                    background: transparent;
                }
                .dimat-client-box td {
                    vertical-align: top;
                    padding: 4px 7px;
                    font-size: 9.5px;
                    line-height: 1.32;
                }
                .dimat-client-inner {
                    width: 100%;
                    border-collapse: collapse;
                }
                .dimat-client-inner td {
                    padding: 0.5px 2px;
                    vertical-align: top;
                }
                .dimat-lbl {
                    font-weight: bold;
                    width: 88px;
                    white-space: nowrap;
                }
                .dimat-lines-table {
                    width: 100%;
                    border-collapse: collapse;
                    border: 1px solid #000;
                    background: transparent !important;
                    margin-bottom: 8px;
                }
                .dimat-lines-table thead th {
                    background-color: #000 !important;
                    color: #fff !important;
                    font-size: 9.5px;
                    font-weight: bold;
                    padding: 5px 6px;
                    border: 1px solid #000;
                    text-transform: uppercase;
                }
                .dimat-lines-table tbody td {
                    border-left: 1px solid #000;
                    border-right: 1px solid #000;
                    border-top: none;
                    border-bottom: none;
                    padding: 3px 5px;
                    vertical-align: top;
                    background: transparent !important;
                    font-size: 8.8px;
                }
                .dimat-desc-inner {
                    width: 100%;
                    border-collapse: collapse;
                    background: transparent !important;
                }
                .dimat-desc-inner td {
                    border: none !important;
                    padding: 0 2px 1px 0 !important;
                    background: transparent !important;
                }
                .dimat-lot-row td {
                    font-size: 8.5px;
                    padding-top: 1px !important;
                    padding-bottom: 2px !important;
                }
                .dimat-bottom-wrap {
                    width: 100%;
                    border-collapse: collapse;
                    page-break-inside: avoid;
                    margin-top: 6px;
                }
                .dimat-bottom-wrap td {
                    vertical-align: top;
                    padding: 0;
                }
                .dimat-totals-tbl {
                    width: 100%;
                    border-collapse: collapse;
                    font-size: 10px;
                }
                .dimat-totals-tbl td {
                    padding: 2px 4px;
                    vertical-align: middle;
                }
                .dimat-total-black {
                    background-color: #000 !important;
                    color: #fff !important;
                    font-size: 13px;
                    font-weight: bold;
                    border-radius: 6px;
                }
                .dimat-total-black td {
                    padding: 6px 8px !important;
                    color: #fff !important;
                }
            </style>

            <!-- Marca de Agua -->
            <div class="dimat-watermark" t-if="o.company_id.logo">
                <img t-att-src="image_data_uri(o.company_id.logo)" style="width: 100%; height: auto;" alt="Watermark"/>
            </div>

            <!-- Preparación de Datos de Cliente, Remitos, Entrega y Observaciones -->
            <t t-set="comm_partner" t-value="o.partner_id.commercial_partner_id"/>
            <t t-set="ship_partner" t-value="o.partner_shipping_id or o.partner_id"/>
            <t t-set="sos" t-value="o.line_ids.sale_line_ids.order_id or (o.env['sale.order'].search([('name', '=', o.invoice_origin)], limit=1) if o.invoice_origin else o.env['sale.order'])"/>
            <t t-set="pickings" t-value="(sos.picking_ids.filtered(lambda p: p.state == 'done') or sos.picking_ids.filtered(lambda p: p.state != 'cancel')) if sos else (o.env['stock.picking'].search([('origin', '=', o.invoice_origin), ('state', '!=', 'cancel')]) if o.invoice_origin else o.env['stock.picking'])"/>
            <t t-set="remito_val" t-value="(o.x_remito if o._fields.get('x_remito') and o.x_remito else ', '.join(pickings.mapped('name'))) or ''"/>
            <t t-set="oc_raw" t-value="o.ref or (o.purchase_order_number if o._fields.get('purchase_order_number') and o.purchase_order_number else '') or (', '.join([s.client_order_ref for s in sos if s.client_order_ref]) if sos else '')"/>
            <t t-set="oc_str" t-value="(oc_raw if 'O.C' in oc_raw.upper() else ('O.C. ' + oc_raw)) if oc_raw else ''"/>
            <t t-set="entregar_en" t-value="('ENTREGAR EN: ' + ship_partner.name) if (o.partner_shipping_id and o.partner_shipping_id != o.partner_id and ship_partner.name) else ''"/>
            <t t-set="has_narration" t-value="not is_html_empty(o.narration)"/>

            <!-- Cuadro Datos del Cliente y Entrega -->
            <table class="dimat-client-box">
                <tr>
                    <td style="width: 56%; border-right: none;">
                        <table class="dimat-client-inner">
                            <tr>
                                <td class="dimat-lbl">Cod. Cliente:</td>
                                <td><span t-out="comm_partner.ref or o.partner_id.ref or ''"/></td>
                            </tr>
                            <tr>
                                <td class="dimat-lbl">Señor/es:</td>
                                <td><strong><span t-out="comm_partner.name"/></strong></td>
                            </tr>
                            <tr>
                                <td class="dimat-lbl">Domicilio:</td>
                                <td><span t-out="', '.join([x for x in [o.partner_id.street, o.partner_id.street2] if x])"/></td>
                            </tr>
                            <tr>
                                <td class="dimat-lbl">Cod. Postal:</td>
                                <td>
                                    <span t-out="o.partner_id.zip or ''"/>
                                    <t t-if="o.partner_id.zip and o.partner_id.city"> - </t>
                                    <span t-out="o.partner_id.city or ''"/>
                                </td>
                            </tr>
                            <tr>
                                <td class="dimat-lbl">Provincia:</td>
                                <td><span t-out="o.partner_id.state_id.name if o.partner_id.state_id else ''"/></td>
                            </tr>
                            <tr>
                                <td class="dimat-lbl">Cond. Iva:</td>
                                <td><span t-out="o.partner_id.l10n_ar_afip_responsibility_type_id.name or ''"/></td>
                            </tr>
                            <tr>
                                <td class="dimat-lbl">Condiciones:</td>
                                <td><span t-out="o.invoice_payment_term_id.name if o.invoice_payment_term_id else ''"/></td>
                            </tr>
                            <tr>
                                <td class="dimat-lbl">Observaciones:</td>
                                <td>
                                    <div t-if="oc_str" t-out="oc_str"/>
                                    <div t-if="entregar_en" t-out="entregar_en"/>
                                    <div t-if="has_narration" t-field="o.narration"/>
                                </td>
                            </tr>
                        </table>
                    </td>
                    <td style="width: 44%;">
                        <table class="dimat-client-inner">
                            <tr>
                                <td class="dimat-lbl">Remitos:</td>
                                <td><span t-out="remito_val"/></td>
                            </tr>
                            <tr><td colspan="2" style="height: 14px;"/></tr>
                            <tr>
                                <td class="dimat-lbl">Cuit:</td>
                                <td>
                                    <t t-if="o.partner_id.vat">
                                        <span t-out="o.partner_id.l10n_ar_formatted_vat if o.partner_id.l10n_ar_vat else o.partner_id.vat"/>
                                    </t>
                                </td>
                            </tr>
                            <tr>
                                <td class="dimat-lbl">Direc. entrega:</td>
                                <td><span t-out="', '.join([x for x in [ship_partner.street, ship_partner.street2] if x])"/></td>
                            </tr>
                            <tr>
                                <td class="dimat-lbl">Loc. entrega:</td>
                                <td><span t-out="ship_partner.city or ''"/></td>
                            </tr>
                            <tr>
                                <td class="dimat-lbl">Prov. entrega:</td>
                                <td><span t-out="ship_partner.state_id.name if ship_partner.state_id else ''"/></td>
                            </tr>
                        </table>
                    </td>
                </tr>
            </table>

            <!-- Cálculos Globales de Líneas / Totales / Lotes -->
            <t t-set="lines" t-value="o.invoice_line_ids.sorted(key=lambda l: (-l.sequence, l.date, l.move_name, -l.id), reverse=True)"/>
            <t t-set="all_inv_lots" t-value="o._get_invoiced_lot_values()"/>
            <t t-set="sum_gross" t-value="0.0"/>
            <t t-set="sum_net" t-value="0.0"/>
            <t t-foreach="o.invoice_line_ids.filtered(lambda l: l.display_type == 'product')" t-as="calc_l">
                <t t-set="calc_vals" t-value="calc_l._l10n_ar_prices_and_taxes()"/>
                <t t-set="sum_gross" t-value="sum_gross + (calc_l.quantity * calc_vals['price_unit'])"/>
                <t t-set="sum_net" t-value="sum_net + calc_vals['price_subtotal']"/>
            </t>
            <t t-set="sum_discount" t-value="max(0.0, sum_gross - sum_net)"/>

            <!-- Tabla de Productos -->
            <table class="dimat-lines-table" name="invoice_line_table">
                <thead>
                    <tr>
                        <th style="width: 14%; text-align: left;">CODIGO</th>
                        <th style="width: 47%; text-align: left;">DESCRIPCIÓN</th>
                        <th style="width: 11%; text-align: right;">CANTIDAD</th>
                        <th style="width: 14%; text-align: right;">PRECIO UNITARIO</th>
                        <th style="width: 14%; text-align: right;">TOTAL</th>
                    </tr>
                </thead>
                <tbody class="invoice_tbody">
                    <t t-set="item_num" t-value="0"/>
                    <t t-foreach="lines" t-as="line">
                        <t t-set="is_fantasy_child" t-value="bool(line._fields.get('dimat_fantasy_parent_id') and line.dimat_fantasy_parent_id)"/>
                        <t t-set="is_fantasy_sec" t-value="bool(line.display_type == 'line_section' and line._fields.get('dimat_is_fantasy') and line.dimat_is_fantasy)"/>

                        <t t-if="not is_fantasy_child">
                            <!-- Producto Normal -->
                            <tr t-if="line.display_type == 'product'">
                                <t t-set="item_num" t-value="item_num + 1"/>
                                <t t-set="l10n_ar_values" t-value="line._l10n_ar_prices_and_taxes()"/>
                                <t t-set="p_code" t-value="line.product_id.default_code or ''"/>
                                <t t-set="raw_desc" t-value="(line.name or '').strip()"/>
                                <t t-set="prefix" t-value="'[' + p_code + '] '"/>
                                <t t-set="clean_desc" t-value="raw_desc[len(prefix):] if (p_code and raw_desc.startswith(prefix)) else raw_desc"/>
                                <t t-set="marca" t-value="line.product_id.x_studio_marca if ('x_studio_marca' in line.product_id._fields and line.product_id.x_studio_marca) else ''"/>

                                <!-- Búsqueda de Lotes y Vencimiento por línea -->
                                <t t-set="is_refund" t-value="o.move_type in ('out_refund', 'in_invoice')"/>
                                <t t-set="sale_moves" t-value="line.sale_line_ids.mapped('move_ids').filtered(lambda m: m.state != 'cancel' and ((m.location_id.usage == 'customer') if is_refund else (m.location_dest_id.usage == 'customer')))"/>
                                <t t-set="done_mls" t-value="sale_moves.filtered(lambda m: m.state == 'done').mapped('move_line_ids').filtered(lambda ml: ml.lot_id and ml.quantity)"/>
                                <t t-set="line_mls" t-value="done_mls or sale_moves.mapped('move_line_ids').filtered(lambda ml: ml.lot_id and ml.quantity)"/>
                                <t t-set="fallback_lots" t-value="[lv for lv in all_inv_lots if lv.get('product_id') == line.product_id.id] if (not line_mls and not line.sale_line_ids and line.product_id) else []"/>

                                <td style="text-align: left;"><span t-out="p_code"/></td>
                                <td>
                                    <table class="dimat-desc-inner">
                                        <tr>
                                            <td style="width: 78%;"><span t-out="item_num"/>- <span t-out="clean_desc"/></td>
                                            <td style="width: 22%; text-align: right;"><span t-out="marca"/></td>
                                        </tr>
                                        <!-- Caso A: Move lines desde SO/Picking -->
                                        <t t-if="line_mls">
                                            <tr class="dimat-lot-row" t-foreach="line_mls" t-as="ml">
                                                <td colspan="2">
                                                    <table style="width: 100%; border-collapse: collapse;">
                                                        <tr>
                                                            <td style="width: 42%;">L:<span t-out="ml.lot_id.name"/></td>
                                                            <td style="width: 34%;">
                                                                V.<span t-if="ml.lot_id.expiration_date" t-field="ml.lot_id.expiration_date" t-options="{'widget': 'date', 'format': 'dd/MM/yyyy'}"/><span t-else="">__/__/__</span>
                                                            </td>
                                                            <td style="width: 24%;"><span t-out="ml.quantity" t-options="{'widget': 'float', 'precision': 2}"/></td>
                                                        </tr>
                                                    </table>
                                                </td>
                                            </tr>
                                        </t>
                                        <!-- Caso B: Factura directa sin SO usando _get_invoiced_lot_values -->
                                        <t t-elif="fallback_lots">
                                            <tr class="dimat-lot-row" t-foreach="fallback_lots" t-as="lv">
                                                <t t-set="lot_rec" t-value="o.env['stock.lot'].browse(lv['lot_id']) if lv.get('lot_id') else False"/>
                                                <td colspan="2">
                                                    <table style="width: 100%; border-collapse: collapse;">
                                                        <tr>
                                                            <td style="width: 42%;">L:<span t-out="lv.get('lot_name') or ''"/></td>
                                                            <td style="width: 34%;">
                                                                V.<span t-if="lot_rec and lot_rec.expiration_date" t-field="lot_rec.expiration_date" t-options="{'widget': 'date', 'format': 'dd/MM/yyyy'}"/><span t-else="">__/__/__</span>
                                                            </td>
                                                            <td style="width: 24%;"><span t-out="lv.get('quantity')"/></td>
                                                        </tr>
                                                    </table>
                                                </td>
                                            </tr>
                                        </t>
                                        <!-- Caso C: Sin lotes asignados -> L: V.__/__/__ -->
                                        <t t-else="">
                                            <tr class="dimat-lot-row">
                                                <td colspan="2">
                                                    <table style="width: 100%; border-collapse: collapse;">
                                                        <tr>
                                                            <td style="width: 42%;">L:</td>
                                                            <td style="width: 34%;">V.__/__/__</td>
                                                            <td style="width: 24%;"><span t-out="line.quantity" t-options="{'widget': 'float', 'precision': 2}"/></td>
                                                        </tr>
                                                    </table>
                                                </td>
                                            </tr>
                                        </t>
                                    </table>
                                </td>
                                <td style="text-align: right;">
                                    <span t-out="line.quantity" t-options="{'widget': 'float', 'precision': 2}"/>
                                </td>
                                <td style="text-align: right;">
                                    <span t-out="l10n_ar_values['price_unit']" t-options="{'widget': 'float', 'precision': 4}"/>
                                </td>
                                <td style="text-align: right;">
                                    <span t-out="l10n_ar_values['price_subtotal']" t-options="{'widget': 'float', 'precision': 2}"/>
                                </td>
                            </tr>

                            <!-- Compatibilidad pasiva con dimat_fantasy_section -->
                            <tr t-elif="is_fantasy_sec">
                                <t t-set="item_num" t-value="item_num + 1"/>
                                <t t-set="dimat_vals" t-value="line._dimat_report_values()"/>
                                <td><span t-out="line.dimat_renglon or ''"/></td>
                                <td><span t-out="item_num"/>- <span t-field="line.name" t-options="{'widget': 'text'}"/></td>
                                <td style="text-align: right;">
                                    <span t-out="line.dimat_fantasy_qty" t-options="{'widget': 'float', 'precision': 2}"/>
                                    <span t-if="line.dimat_fantasy_uom" t-out="line.dimat_fantasy_uom"/>
                                </td>
                                <td style="text-align: right;">
                                    <span t-out="line.dimat_fantasy_price_unit" t-options="{'widget': 'float', 'precision': 4}"/>
                                </td>
                                <td style="text-align: right;">
                                    <span t-out="dimat_vals['amount']" t-options="{'widget': 'float', 'precision': 2}"/>
                                </td>
                            </tr>

                            <!-- Sección Normal -->
                            <tr t-elif="line.display_type == 'line_section'" style="font-weight: bold;">
                                <td colspan="5" style="padding-top: 5px; padding-bottom: 3px;">
                                    <span t-field="line.name" t-options="{'widget': 'text'}"/>
                                </td>
                            </tr>

                            <!-- Nota -->
                            <tr t-elif="line.display_type == 'line_note'" style="font-style: italic;">
                                <td colspan="5">
                                    <span t-field="line.name" t-options="{'widget': 'text'}"/>
                                </td>
                            </tr>
                        </t>
                    </t>
                    <!-- Fila final de cierre inferior de tabla -->
                    <tr>
                        <td style="border-bottom: 1px solid #000; padding: 2px;"/><td style="border-bottom: 1px solid #000;"/><td style="border-bottom: 1px solid #000;"/><td style="border-bottom: 1px solid #000;"/><td style="border-bottom: 1px solid #000;"/>
                    </tr>
                </tbody>
            </table>

            <!-- Datos legales adicionales ARCA (Moneda extranjera, CBU MiPyME, Monotributo, WSBFE) -->
            <div style="font-size: 8.5px; margin-bottom: 4px;" t-if="o.l10n_ar_afip_concept in ['2', '3', '4'] or o.currency_id != o.company_id.currency_id or (o.l10n_latam_document_type_id.code in ['201', '206', '211', '202', '207', '212'] and o.partner_bank_id) or (o.partner_id.l10n_ar_afip_responsibility_type_id.code in ['6', '13'] and o.l10n_latam_document_type_id.l10n_ar_letter == 'A') or o.journal_id.l10n_ar_afip_ws == 'wsbfe'">
                <div t-if="o.l10n_ar_afip_concept in ['2', '3', '4'] and o.l10n_ar_afip_service_start and o.l10n_ar_afip_service_end">
                    <strong>Período facturado:</strong> <span t-field="o.l10n_ar_afip_service_start" t-options="{'widget': 'date', 'format': 'dd/MM/yyyy'}"/> al <span t-field="o.l10n_ar_afip_service_end" t-options="{'widget': 'date', 'format': 'dd/MM/yyyy'}"/>
                </div>
                <div t-if="o.currency_id != o.company_id.currency_id">
                    <strong>Moneda:</strong> <span t-out="'%s - %s' % (o.currency_id.name, o.currency_id.currency_unit_label)"/> |
                    1 <span t-out="o.currency_id.name"/> = <span t-out="1 / o.invoice_currency_rate" t-options="{'widget': 'float', 'precision': 2}"/> <span t-out="o.company_currency_id.name"/>
                    <t t-if="o.company_id.l10n_ar_invoice_report_ars_amount">
                        — El total en Pesos Argentinos asciende a <span t-out="abs(o.amount_total_signed)" t-options="{'widget': 'monetary', 'display_currency': o.company_id.currency_id}"/>
                    </t>
                </div>
                <div t-if="o.l10n_latam_document_type_id.code in ['201', '206', '211', '202', '207', '212'] and o.partner_bank_id">
                    <strong>CBU para el pago:</strong> <span t-out="o.partner_bank_id.acc_number or ''"/>
                </div>
                <div t-if="o.partner_id.l10n_ar_afip_responsibility_type_id.code in ['6', '13'] and o.l10n_latam_document_type_id.l10n_ar_letter == 'A'">
                    El crédito fiscal discriminado en el presente comprobante, sólo podrá ser computado a efectos del Régimen de Sostenimiento e Inclusión Fiscal para Pequeños Contribuyentes de la Ley N° 27.618.
                </div>
                <div t-if="o.journal_id.l10n_ar_afip_ws == 'wsbfe'">
                    EL ADQUIRENTE ASUME EL COMPROMISO DE NO EXPORTAR EL BIEN DURANTE EL TÉRMINO DE TRES (3) AÑOS A PARTIR DE LA ADQUISICIÓN.
                </div>
            </div>

            <!-- Bloque Inferior: QR + CAE (Izquierda) | SON Pesos + Ley 27.743 + Totales (Derecha) -->
            <t t-set="int_part" t-value="int(o.amount_total // 1)"/>
            <t t-set="cents" t-value="int(round((o.amount_total - int_part) * 100))"/>
            <t t-set="int_part" t-value="int_part + 1 if cents == 100 else int_part"/>
            <t t-set="cents" t-value="0 if cents == 100 else cents"/>
            <t t-set="words_base" t-value="o.currency_id.with_context(lang='es_AR').amount_to_text(int_part).upper()"/>
            <t t-set="amount_words_final" t-value="(words_base.split(' PESO')[0] + (' CON %02d/100' % cents)) if o.currency_id.name == 'ARS' else o.currency_id.with_context(lang='es_AR').amount_to_text(o.amount_total).upper()"/>
            <t t-set="l10n_ar_custom_tax_summary" t-value="o._l10n_ar_get_invoice_custom_tax_summary_for_report()"/>
            <t t-set="tax_totals" t-value="o._l10n_ar_get_invoice_totals_for_report()"/>

            <table class="dimat-bottom-wrap">
                <tr>
                    <!-- Columna Izquierda: QR ARCA + CAE + VTO -->
                    <td style="width: 44%; padding-right: 8px; padding-top: 10px;">
                        <table style="width: 100%; border-collapse: collapse;">
                            <tr>
                                <td style="width: 102px; vertical-align: middle;">
                                    <img t-if="o.l10n_ar_afip_qr_code" t-att-src="'/report/barcode/?barcode_type=QR&amp;value=%s&amp;width=400&amp;height=400' % o.l10n_ar_afip_qr_code" alt="QR Code" style="width: 94px; height: 94px;"/>
                                </td>
                                <td style="vertical-align: middle; padding-left: 6px; font-size: 10.5px;">
                                    <t t-if="o.journal_id.l10n_ar_afip_pos_system and o.journal_id.l10n_ar_afip_pos_system != 'II_IM'">
                                        <div style="margin-bottom: 3px;"><strong>CAE:</strong> <span t-field="o.l10n_ar_afip_auth_code"/></div>
                                        <div><strong>VTO:</strong> <span t-field="o.l10n_ar_afip_auth_code_due" t-options="{'widget': 'date', 'format': 'dd/MM/yyyy'}"/></div>
                                    </t>
                                </td>
                            </tr>
                        </table>
                        <div t-if="o.company_id.country_id.code == 'AR' and o.journal_id.qr_code and o.payment_state != 'paid'" style="margin-top: 6px; text-align: left;">
                            <div style="font-size: 8.5px; font-weight: bold;" t-field="o.journal_id.qr_code_label"/>
                            <img t-att-src="'/report/barcode/?barcode_type=QR&amp;value=%s&amp;width=128&amp;height=128' % o.journal_id.qr_code" style="height: 70px;"/>
                        </div>
                    </td>

                    <!-- Columna Derecha: Monto en letras + Ley 27.743 + Cuadro de Totales -->
                    <td style="width: 56%;">
                        <div style="font-size: 9px; margin-bottom: 2px;">
                            SON <span t-out="o.currency_id.currency_unit_label or 'Pesos'"/>
                        </div>
                        <div style="font-size: 9px; line-height: 1.25; margin-bottom: 3px;">
                            <span t-out="amount_words_final"/>
                        </div>
                        <div t-if="l10n_ar_custom_tax_summary" style="text-align: right; font-size: 9.5px; margin-bottom: 3px;">
                            Régimen de transparencia fiscal ley 27743
                        </div>

                        <table class="dimat-totals-tbl">
                            <tr>
                                <td style="width: 52%; font-weight: bold;">SUBTOTAL</td>
                                <td style="width: 6%; font-weight: bold; text-align: center;"><span t-out="o.currency_id.symbol"/></td>
                                <td style="width: 42%; text-align: right;">
                                    <span t-out="sum_gross" t-options="{'widget': 'float', 'precision': 2}"/>
                                </td>
                            </tr>
                            <tr>
                                <td style="font-weight: bold;">DESCUENTO</td>
                                <td style="font-weight: bold; text-align: center;"><span t-out="o.currency_id.symbol"/></td>
                                <td style="text-align: right;">
                                    <span t-if="sum_discount &gt; 0.005" t-out="sum_discount" t-options="{'widget': 'float', 'precision': 2}"/>
                                </td>
                            </tr>
                            <tr>
                                <td style="font-weight: bold;">SUBTOTAL</td>
                                <td style="font-weight: bold; text-align: center;"><span t-out="o.currency_id.symbol"/></td>
                                <td style="text-align: right;">
                                    <span t-out="sum_net" t-options="{'widget': 'float', 'precision': 2}"/>
                                </td>
                            </tr>

                            <!-- Caso B / C: Transparencia Fiscal Ley 27.743 (informativo) -->
                            <t t-if="o._l10n_ar_include_vat()">
                                <t t-foreach="l10n_ar_custom_tax_summary" t-as="detail">
                                    <tr>
                                        <td style="font-weight: bold;" t-out="detail['name'].upper()"/>
                                        <td style="font-weight: bold; text-align: center;"><span t-out="o.currency_id.symbol"/></td>
                                        <td style="text-align: right;" t-out="detail['formatted_tax_amount_currency'].replace(o.currency_id.symbol, '').strip()"/>
                                    </tr>
                                </t>
                                <!-- Fila extra de percepciones / espacio como en formato -->
                                <t t-set="extra_groups" t-value="[g for sub in tax_totals.get('subtotals', []) for g in sub.get('tax_groups', [])]"/>
                                <tr t-if="not extra_groups">
                                    <td/>
                                    <td style="font-weight: bold; text-align: center;"><span t-out="o.currency_id.symbol"/></td>
                                    <td/>
                                </tr>
                                <tr t-foreach="extra_groups" t-as="grp">
                                    <td style="font-weight: bold;" t-out="grp['group_name'].upper()"/>
                                    <td style="font-weight: bold; text-align: center;"><span t-out="o.currency_id.symbol"/></td>
                                    <td style="text-align: right;">
                                        <span t-out="grp['tax_amount_currency']" t-options="{'widget': 'float', 'precision': 2}"/>
                                    </td>
                                </tr>
                            </t>

                            <!-- Caso A / M / E: Discriminación de IVA y Percepciones -->
                            <t t-else="">
                                <t t-foreach="tax_totals.get('subtotals', [])" t-as="sub">
                                    <tr t-foreach="sub.get('tax_groups', [])" t-as="grp">
                                        <td style="font-weight: bold;" t-out="grp['group_name'].upper()"/>
                                        <td style="font-weight: bold; text-align: center;"><span t-out="o.currency_id.symbol"/></td>
                                        <td style="text-align: right;">
                                            <span t-out="grp['tax_amount_currency']" t-options="{'widget': 'float', 'precision': 2}"/>
                                        </td>
                                    </tr>
                                </t>
                            </t>

                            <!-- Total Final -->
                            <tr><td colspan="3" style="height: 3px;"/></tr>
                            <tr class="dimat-total-black">
                                <td>TOTAL</td>
                                <td style="text-align: center;"><span t-out="o.currency_id.symbol"/></td>
                                <td style="text-align: right;">
                                    <span t-out="o.amount_total" t-options="{'widget': 'float', 'precision': 2}"/>
                                </td>
                            </tr>
                        </table>
                    </td>
                </tr>
            </table>
        </div>
    </xpath>
</data>"""

def deploy_dimat_invoice_views(env, dry_run=True):
    View = env['ir.ui.view']
    parent_view = env.ref('l10n_ar.report_invoice_document')

    # 1. Crear o actualizar vista header
    hdr = View.search([('key', '=', 'dimat.invoice_custom_header')], limit=1)
    hdr_vals = {
        'name': 'dimat.invoice_custom_header',
        'key': 'dimat.invoice_custom_header',
        'type': 'qweb',
        'mode': 'primary',
        'priority': 16,
        'active': True,
        'arch_db': ARCH_HEADER,
    }
    if hdr:
        hdr.write(hdr_vals)
        print(f"[INFO] Header actualizado ID={hdr.id}")
    else:
        hdr = View.create(hdr_vals)
        print(f"[INFO] Header creado ID={hdr.id}")

    # 2. Crear o actualizar vista heredada del documento
    doc_v = View.search([('key', '=', 'dimat.report_invoice_document')], limit=1)
    doc_vals = {
        'name': 'dimat.report_invoice_document',
        'key': 'dimat.report_invoice_document',
        'type': 'qweb',
        'mode': 'extension',
        'inherit_id': parent_view.id,
        'priority': 99,
        'active': True,
        'arch_db': ARCH_BODY,
    }
    if doc_v:
        doc_v.write(doc_vals)
        print(f"[INFO] Reporte heredado actualizado ID={doc_v.id}")
    else:
        doc_v = View.create(doc_vals)
        print(f"[INFO] Reporte heredado creado ID={doc_v.id}")

    # 3. Test de renderizado real en Factura A (46) y Factura B (7)
    test_ids = env['account.move'].search([('id', 'in', [46, 7]), ('state', '=', 'posted')]).ids
    if not test_ids:
        test_ids = env['account.move'].search([('move_type', '=', 'out_invoice'), ('state', '=', 'posted')], limit=2).ids

    print(f"[TEST] Renderizando QWeb HTML para facturas IDs={test_ids} ...")
    html, _ = env['ir.actions.report']._render_qweb_html('account.account_invoices', test_ids)
    print(f"[TEST OK] HTML generado correctamente ({len(html)} bytes).")

    if not dry_run and DEACTIVATE_MANUAL_VIEW_1954:
        v1954 = View.browse(1954).exists()
        if v1954 and v1954.active:
            v1954.active = False
            print("[INFO] Vista manual ID=1954 desactivada.")

    if dry_run:
        env.cr.rollback()
        print("[DRY-RUN] Rollback ejecutado. Ningún cambio fue guardado aún.")
    else:
        env.cr.commit()
        print("[COMMIT] Vistas guardadas correctamente en base de datos.")

deploy_dimat_invoice_views(env, dry_run=DRY_RUN)
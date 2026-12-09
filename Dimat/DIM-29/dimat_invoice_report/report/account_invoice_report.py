import re
from typing import Any

from odoo import api, models

try:
    from num2words import num2words
except ImportError:
    num2words = None


class ReportAccountInvoiceDimat(models.AbstractModel):
    _inherit = "report.account.report_invoice"

    @api.model
    def _get_report_values(self, docids: list[int], data: dict[str, Any] | None = None) -> dict[str, Any]:
        rslt = super()._get_report_values(docids, data=data)
        docs = rslt.get("docs") or self.env["account.move"].browse(docids)
        rslt["dimat_moves_data"] = {
            move.id: self._prepare_dimat_move_data(move) for move in docs
        }
        return rslt

    @api.model
    def _prepare_dimat_move_data(self, move: Any) -> dict[str, Any]:
        """Build all presentation values for a single account.move PDF without touching account.move."""
        company = move.company_id
        comp_partner = company.partner_id
        pos_partner = move.journal_id.l10n_ar_afip_pos_partner_id or comp_partner
        pos_comm = pos_partner.commercial_partner_id

        # 1. Emitter & Document Header
        addr_p = pos_partner if (pos_partner.street or pos_partner.city) else comp_partner
        state = addr_p.state_id or comp_partner.state_id
        state_line = ""
        if state:
            is_caba = "ciudad aut" in (state.name or "").lower() or (state.code or "").upper() in ("C", "CABA")
            state_line = state.name if is_caba else f"Pcia. de {state.name}"

        if pos_comm.l10n_ar_gross_income_type == "exempt":
            iibb = "Exento"
        elif pos_comm.l10n_ar_gross_income_number:
            iibb = pos_comm.l10n_ar_gross_income_number
        elif company.l10n_ar_gross_income_type == "exempt":
            iibb = "Exento"
        else:
            iibb = company.l10n_ar_gross_income_number or ""

        start_dt = (
            pos_comm.start_date
            if ("start_date" in pos_comm._fields and pos_comm.start_date)
            else company.l10n_ar_afip_start_date
        )
        doc_type = move.l10n_latam_document_type_id.with_context(lang="es_AR")
        doc_title = (doc_type.report_name or "FACTURA").upper()
        doc_code = doc_type.code or ""

        emitter = {
            "street_line": ", ".join(x for x in [addr_p.street, addr_p.street2] if x),
            "zip_code": addr_p.zip or comp_partner.zip or "",
            "city": addr_p.city or comp_partner.city or "",
            "state_line": state_line,
            "phone": pos_partner.phone or company.phone or comp_partner.phone or "",
            "email": pos_partner.email or company.email or comp_partner.email or "",
            "iibb": iibb,
            "start_date_str": start_dt.strftime("%d/%m/%Y") if start_dt else "",
            "cuit": pos_partner.l10n_ar_formatted_vat or comp_partner.l10n_ar_formatted_vat or company.vat or "",
            "afip_resp": (
                pos_partner.l10n_ar_afip_responsibility_type_id.name
                or company.l10n_ar_afip_responsibility_type_id.name
                or ""
            ),
            "doc_title": doc_title,
            "doc_title_long": len(doc_title) > 16,
            "doc_letter": doc_type.l10n_ar_letter or "",
            "doc_code_str": f"COD. {int(doc_code):03d}" if doc_code.isdigit() else doc_code,
        }

        # 2. Client, Delivery & Remitos
        partner = move.partner_id
        comm = partner.commercial_partner_id
        ship = move.partner_shipping_id or partner
        is_refund = move.move_type in ("out_refund", "in_invoice")

        sale_orders = move.invoice_line_ids.sale_line_ids.order_id
        if not sale_orders and move.invoice_origin:
            origins = [o.strip() for o in move.invoice_origin.split(",") if o.strip()]
            if origins:
                sale_orders = self.env["sale.order"].search([("name", "in", origins)])

        if "x_remito" in move._fields and move.x_remito:
            remitos_str = str(move.x_remito).strip()
        else:
            target_code = "incoming" if is_refund else "outgoing"
            pickings = self.env["stock.picking"]
            if sale_orders:
                cands = sale_orders.picking_ids.filtered(lambda p: p.state != "cancel")
                pickings = (
                    cands.filtered(lambda p: p.state == "done" and p.picking_type_code == target_code)
                    or cands.filtered(lambda p: p.state == "done")
                    or cands.filtered(lambda p: p.picking_type_code == target_code)
                    or cands
                )
            elif move.invoice_origin:
                origins = [o.strip() for o in move.invoice_origin.split(",") if o.strip()]
                if origins:
                    cands = self.env["stock.picking"].search(
                        [("origin", "in", origins), ("state", "!=", "cancel")]
                    )
                    pickings = cands.filtered(lambda p: p.state == "done") or cands

            remito_nums: list[str] = []
            for p in pickings:
                if "voucher_ids" in p._fields and p.voucher_ids:
                    num = ", ".join(v.display_name for v in p.voucher_ids if v.display_name)
                elif "l10n_latam_document_number" in p._fields and p.l10n_latam_document_number:
                    num = p.l10n_latam_document_number
                else:
                    num = p.name or ""
                if num and num not in remito_nums:
                    remito_nums.append(num)
            remitos_str = ", ".join(remito_nums)

        oc_list: list[str] = []
        if move.ref:
            oc_list.append(move.ref.strip())
        elif "purchase_order_number" in move._fields and move.purchase_order_number:
            oc_list.append(str(move.purchase_order_number).strip())
        elif sale_orders:
            for so in sale_orders:
                if so.client_order_ref and so.client_order_ref.strip() not in oc_list:
                    oc_list.append(so.client_order_ref.strip())
        oc_raw = ", ".join(x for x in oc_list if x)
        oc_str = (
            (oc_raw if ("O.C" in oc_raw.upper() or oc_raw.upper().startswith("OC ")) else f"O.C. {oc_raw}")
            if oc_raw
            else ""
        )

        entregar_en = ""
        if (
            move.partner_shipping_id
            and move.partner_shipping_id != partner
            and ship.name
            and ship.name.strip().upper() != (comm.name or "").strip().upper()
        ):
            entregar_en = f"ENTREGAR EN:{ship.name.strip()}"

        zip_val = partner.zip or comm.zip or ""
        city_val = partner.city or comm.city or ""
        bill_addr_p = partner if (partner.street or partner.street2) else comm

        client = {
            "client_code": comm.ref or partner.ref or "",
            "client_name": comm.name or partner.name or "",
            "billing_street": ", ".join(x for x in [bill_addr_p.street, bill_addr_p.street2] if x),
            "zip_city": f"{zip_val} - {city_val}" if (zip_val and city_val) else (zip_val or city_val),
            "billing_state": (partner.state_id or comm.state_id).name or "",
            "afip_resp": (
                partner.l10n_ar_afip_responsibility_type_id.name
                or comm.l10n_ar_afip_responsibility_type_id.name
                or ""
            ),
            "payment_term": move.invoice_payment_term_id.name or "",
            "remitos": remitos_str,
            "cuit": (
                (comm.l10n_ar_formatted_vat or partner.l10n_ar_formatted_vat or comm.vat or partner.vat or "")
                if (comm.vat or partner.vat)
                else ""
            ),
            "ship_street": ", ".join(x for x in [ship.street, ship.street2] if x),
            "ship_city": ship.city or "",
            "ship_state": ship.state_id.name if ship.state_id else "",
            "oc_str": oc_str,
            "entregar_en": entregar_en,
        }

        # 3. Product Lines, Lots & Subtotals
        all_inv_lots = move._get_invoiced_lot_values()
        lines_by_id: dict[int, dict[str, Any]] = {}
        sum_gross = 0.0
        sum_net = 0.0

        for line in move.invoice_line_ids.filtered(lambda l: l.display_type == "product"):
            ld = self._prepare_dimat_line_data(line, is_refund=is_refund, all_invoiced_lots=all_inv_lots)
            lines_by_id[line.id] = ld
            sum_gross += line.quantity * ld["price_unit"]
            sum_net += ld["price_subtotal"]

        # 4. Totals, Tax Summary & Ley 27.743
        sum_discount = max(0.0, sum_gross - sum_net)
        if sum_discount < 0.005:
            sum_discount = 0.0

        include_vat = move._l10n_ar_include_vat()
        custom_tax_summary = move._l10n_ar_get_invoice_custom_tax_summary_for_report()
        tax_totals = move._l10n_ar_get_invoice_totals_for_report()
        symbol = move.currency_id.symbol or "$"

        tax_rows: list[dict[str, Any]] = []
        if include_vat:
            for detail in custom_tax_summary:
                raw_name = (detail.get("name") or "IVA CONTENIDO").upper()
                clean_name = raw_name.replace(symbol.upper(), "").replace("$", "").strip()
                if isinstance(detail.get("tax_amount_currency"), (int, float)):
                    tax_rows.append(
                        {"label": clean_name, "amount": float(detail["tax_amount_currency"]), "formatted": False}
                    )
                else:
                    fmt_str = (detail.get("formatted_tax_amount_currency") or "").replace(symbol, "").replace("$", "").strip()
                    tax_rows.append({"label": clean_name, "amount": 0.0, "formatted": fmt_str})

        for sub in tax_totals.get("subtotals", []):
            for grp in sub.get("tax_groups", []):
                tax_rows.append(
                    {
                        "label": (grp.get("group_name") or "").upper(),
                        "amount": float(grp.get("tax_amount_currency", 0.0)),
                        "formatted": False,
                    }
                )

        curr_code = (move.currency_id.name or "").upper()
        plural_map = {
            "ARS": "Pesos",
            "USD": "Dólares Estadounidenses",
            "EUR": "Euros",
            "BRL": "Reales",
            "UYU": "Pesos Uruguayos",
        }
        curr_label = plural_map.get(curr_code) or (move.currency_id.currency_unit_label or "Pesos").strip()
        if curr_label.lower() == "peso":
            curr_label = "Pesos"

        totals = {
            "currency_plural": curr_label,
            "amount_words": self._amount_to_words_ar(move),
            "show_transparency_legend": bool(custom_tax_summary),
            "sum_gross": sum_gross,
            "sum_discount": sum_discount,
            "sum_net": sum_net,
            "tax_rows": tax_rows,
            "empty_rows_count": 1 if len(tax_rows) <= 1 else 0,
            "amount_total": move.amount_total,
        }

        return {
            "emitter": emitter,
            "client": client,
            "lines_by_id": lines_by_id,
            "totals": totals,
        }

    @api.model
    def _prepare_dimat_line_data(
        self, line: Any, is_refund: bool, all_invoiced_lots: list[dict[str, Any]]
    ) -> dict[str, Any]:
        """Prepare code, clean description, brand, prices, and lot/expiration rows for one line."""
        product = line.product_id
        code = (product.default_code or "").strip() if product else ""

        brand = ""
        if product and "x_studio_marca" in product._fields and product.x_studio_marca:
            val = product.x_studio_marca
            brand = (val.display_name if hasattr(val, "display_name") else str(val)).strip()
        elif "product_marca" in line._fields and line.product_marca:
            brand = str(line.product_marca).strip()

        clean_desc = (line.name or "").strip()
        if brand:
            clean_desc = re.sub(r"^\s*\[" + re.escape(brand) + r"\]\s*", "", clean_desc, flags=re.IGNORECASE)
        if code:
            clean_desc = re.sub(r"^\s*\[" + re.escape(code) + r"\]\s*", "", clean_desc, flags=re.IGNORECASE)

        prices = line._l10n_ar_prices_and_taxes()

        def _fmt_exp(lot_rec: Any, ml_rec: Any = False) -> str:
            exp_val = False
            if lot_rec and "expiration_date" in lot_rec._fields and lot_rec.expiration_date:
                exp_val = lot_rec.expiration_date
            elif ml_rec and "expiration_date" in ml_rec._fields and ml_rec.expiration_date:
                exp_val = ml_rec.expiration_date
            elif (
                ml_rec
                and ml_rec.move_id
                and "quick_expiration_date" in ml_rec.move_id._fields
                and ml_rec.move_id.quick_expiration_date
            ):
                exp_val = ml_rec.move_id.quick_expiration_date
            return exp_val.strftime("%d/%m/%Y") if exp_val else "__/__/____"

        lot_rows: list[dict[str, Any]] = []
        sale_moves = line.sale_line_ids.mapped("move_ids").filtered(
            lambda m: m.state != "cancel"
            and ((m.location_id.usage == "customer") if is_refund else (m.location_dest_id.usage == "customer"))
        )
        target_moves = sale_moves.filtered(lambda m: m.state == "done") or sale_moves
        move_lines = target_moves.mapped("move_line_ids").filtered(
            lambda ml: (ml.lot_id or ml.lot_name) and ml.quantity > 0
        )

        if move_lines:
            for ml in move_lines:
                qty = ml.quantity
                if ml.product_uom_id and line.product_uom_id and ml.product_uom_id != line.product_uom_id:
                    qty = ml.product_uom_id._compute_quantity(qty, line.product_uom_id)
                lot_rows.append(
                    {
                        "lot_name": ml.lot_id.name if ml.lot_id else (ml.lot_name or ""),
                        "exp_str": _fmt_exp(ml.lot_id, ml_rec=ml),
                        "qty": qty,
                        "qty_formatted": False,
                    }
                )
        elif not line.sale_line_ids and product and all_invoiced_lots:
            for lv in (x for x in all_invoiced_lots if x.get("product_id") == product.id):
                lot_rec = self.env["stock.lot"].browse(lv["lot_id"]) if lv.get("lot_id") else self.env["stock.lot"]
                lot_rows.append(
                    {
                        "lot_name": lv.get("lot_name") or "",
                        "exp_str": _fmt_exp(lot_rec),
                        "qty": 0.0,
                        "qty_formatted": str(lv.get("quantity") or ""),
                    }
                )

        if not lot_rows:
            lot_rows.append(
                {
                    "lot_name": "",
                    "exp_str": "__/__/____",
                    "qty": line.quantity,
                    "qty_formatted": False,
                }
            )

        return {
            "code": code,
            "description": clean_desc,
            "brand": brand,
            "quantity": line.quantity,
            "price_unit": prices["price_unit"],
            "price_subtotal": prices["price_subtotal"],
            "lot_rows": lot_rows,
        }

    @api.model
    def _amount_to_words_ar(self, move: Any) -> str:
        """Format invoice total into Spanish uppercase words with 'CON XX/100'."""
        total = abs(move.amount_total)
        int_part = int(total // 1)
        cents = int(round((total - int_part) * 100))
        if cents >= 100:
            int_part += 1
            cents = 0

        words_int = ""
        if num2words is not None:
            try:
                words_int = num2words(int_part, lang="es").upper()
            except Exception:
                words_int = ""

        if not words_int:
            raw_words = move.currency_id.with_context(lang="es_AR").amount_to_text(int_part).upper()
            words_int = raw_words.split(" PESO")[0].split(" DÓLAR")[0].split(" DOLAR")[0].strip()
            if words_int.endswith(" Y UN"):
                words_int = f"{words_int}O"
            elif words_int == "UN":
                words_int = "UNO"

        return f"{words_int} CON {cents:02d}/100"


class ReportAccountInvoiceWithPaymentsDimat(models.AbstractModel):
    _inherit = "report.account.report_invoice_with_payments"

    @api.model
    def _get_report_values(self, docids: list[int], data: dict[str, Any] | None = None) -> dict[str, Any]:
        rslt = super()._get_report_values(docids, data=data)
        if "dimat_moves_data" not in rslt:
            base_report = self.env["report.account.report_invoice"]
            docs = rslt.get("docs") or self.env["account.move"].browse(docids)
            rslt["dimat_moves_data"] = {
                move.id: base_report._prepare_dimat_move_data(move) for move in docs
            }
        return rslt

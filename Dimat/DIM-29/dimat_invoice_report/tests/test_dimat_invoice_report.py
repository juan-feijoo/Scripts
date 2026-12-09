from odoo.tests import TransactionCase, tagged


@tagged("post_install", "-at_install")
class TestDimatInvoiceReport(TransactionCase):
    def test_report_abstract_model_and_qweb_render(self):
        """Verify AbstractModel report values and QWeb HTML rendering without touching account.move."""
        moves = self.env["account.move"].search(
            [("move_type", "=", "out_invoice"), ("state", "=", "posted")],
            limit=1,
        )
        if not moves:
            return
        move = moves[0]
        report_model = self.env["report.account.report_invoice_with_payments"]
        vals = report_model._get_report_values(move.ids)

        self.assertIn("dimat_moves_data", vals)
        dm = vals["dimat_moves_data"][move.id]
        self.assertIn("doc_title", dm["emitter"])
        self.assertIn("client_name", dm["client"])
        self.assertNotEqual(dm["totals"]["currency_plural"], "Peso")

        html, _ = self.env["ir.actions.report"]._render_qweb_html(
            "account.account_invoices", move.ids
        )
        self.assertTrue(html)

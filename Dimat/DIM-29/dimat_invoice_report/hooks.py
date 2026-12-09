import logging

from odoo.api import Environment

_logger = logging.getLogger(__name__)


def post_init_hook(env: Environment) -> None:
    """Deactivate legacy orphan QWeb views injected manually without XML ID.

    Prevents priority=99 shell-injected test views or manual view 'report_invoice_document_remito'
    from overriding this module's versioned QWeb inheritance.
    """
    View = env["ir.ui.view"].with_context(active_test=False)
    orphan_candidates = View.search(
        [
            ("type", "=", "qweb"),
            ("active", "=", True),
            "|",
            ("key", "in", ["dimat.invoice_custom_header", "dimat.report_invoice_document"]),
            ("name", "=", "report_invoice_document_remito"),
        ]
    )
    to_deactivate = View
    if orphan_candidates:
        tracked_res_ids = set(
            env["ir.model.data"]
            .sudo()
            .search([("model", "=", "ir.ui.view"), ("res_id", "in", orphan_candidates.ids)])
            .mapped("res_id")
        )
        to_deactivate = orphan_candidates.filtered(lambda v: v.id not in tracked_res_ids)
    if to_deactivate:
        ids_info = [(v.id, v.name, v.key) for v in to_deactivate]
        to_deactivate.write({"active": False})
        _logger.info(
            "dimat_invoice_report: deactivated orphan manual QWeb views without XML ID: %s",
            ids_info,
        )

{
    "name": "Dimat - Formato de Factura ARCA",
    "version": "18.0.1.0.0",
    "category": "Accounting/Localizations",
    "summary": "Formato PDF personalizado de facturas, notas de crédito y débito para Droguería Dimat",
    "author": "Outsource Argentina",
    "license": "LGPL-3",
    "depends": [
        "account",
        "l10n_ar",
        "l10n_ar_edi",
        "l10n_ar_ux",
        "sale_stock",
    ],
    "data": [
        "report/paperformat_data.xml",
        "report/report_invoice_templates.xml",
    ],
    "assets": {
        "web.report_assets_common": [
            "dimat_invoice_report/static/src/scss/report_invoice.scss",
        ],
    },
    "post_init_hook": "post_init_hook",
    "installable": True,
    "application": False,
    "auto_install": False,
}

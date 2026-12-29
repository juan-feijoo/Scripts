# -*- coding: utf-8 -*-
import json

h('04 - EXPORT PRODUCTOS ACTIVOS (JSONL CON PREFIJO PROD|)')

PT = env['product.template']
has_storable = has_field('product.template', 'is_storable')
has_uom_po = has_field('product.template', 'uom_po_id')
has_uom_ids = has_field('product.template', 'uom_ids')
has_tags = has_field('product.template', 'product_tag_ids')
has_tracking = has_field('product.template', 'tracking')
has_exp = has_field('product.template', 'use_expiration_date')

activos = PT.search([('active', '=', True)], order='default_code, id')
print('TOTAL_ACTIVOS=%s' % len(activos))

for p in activos:
    rec = {
        'id': p.id,
        'default_code': p.default_code or '',
        'name': p.name or '',
        'type': p.type if has_field('product.template', 'type') else '',
        'is_storable': bool(p.is_storable) if has_storable else None,
        'categ': p.categ_id.complete_name if p.categ_id else '',
        'categ_id': p.categ_id.id if p.categ_id else None,
        'uom': p.uom_id.name if p.uom_id else '',
        'uom_id': p.uom_id.id if p.uom_id else None,
        'uom_po': p.uom_po_id.name if (has_uom_po and p.uom_po_id) else '',
        'uom_ids': p.uom_ids.mapped('name') if has_uom_ids else [],
        'tags': p.product_tag_ids.mapped('name') if has_tags else [],
        'company_id': p.company_id.id if p.company_id else None,
        'sale_ok': bool(p.sale_ok),
        'purchase_ok': bool(p.purchase_ok),
        'tracking': p.tracking if has_tracking else '',
        'use_expiration_date': bool(p.use_expiration_date) if has_exp else None,
        'barcode': p.barcode or '',
        'variant_count': len(p.product_variant_ids),
    }
    print('PROD|' + json.dumps(rec, ensure_ascii=False))

print('FIN_EXPORT=%s' % len(activos))

# -*- coding: utf-8 -*-
"""Da de alta los 79 productos faltantes (64 con almacenable SI/NO + 15 vacíos).

Uso:
  DRY-RUN (default, hace rollback):
    echo "exec(open('scripts/02_alta_faltantes.py').read())" | odoo-bin shell -d $PGDATABASE --no-http --log-level=warn
  COMMIT REAL:
    DRY_RUN=0 odoo-bin shell -d $PGDATABASE --no-http --log-level=warn <<< "exec(open('scripts/02_alta_faltantes.py').read())"
"""
import json
import os

DRY_RUN = os.environ.get('DRY_RUN', '1').strip() not in ('0', 'false', 'False', 'no', 'NO')
BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) if '__file__' in globals() else os.path.expanduser('~/tmp/carga_y_recodificacion')
DATA_FILE = os.path.join(BASE_DIR, 'data', 'data_altas.json')

print('=' * 100)
print('02 - ALTA DE 79 PRODUCTOS FALTANTES | DRY_RUN=%s' % DRY_RUN)
print('=' * 100)
print('Data file: %s' % DATA_FILE)

with open(DATA_FILE, encoding='utf-8') as f:
    rows = json.load(f)

PT = env['product.template']
UOM = env['uom.uom']
CAT = env['product.category']
TAG = env['product.tag']

# Cache UdMs activas por nombre exacto (case-insensitive)
uoms = {u.name.strip().lower(): u for u in UOM.search([('active', '=', True)])}
# Cache etiquetas existentes por nombre exacto (case-insensitive)
tags = {t.name.strip().lower(): t for t in TAG.search([])}

created = 0
skipped_exists = 0
created_tags = []
errors = []

for r in rows:
    sku = r['default_code']
    existing = PT.search([('active', '=', True), ('default_code', '=', sku)], limit=1)
    if existing:
        skipped_exists += 1
        print('  [SKIP] Ya existe %s (id=%s, name=%r)' % (sku, existing.id, existing.name))
        continue

    uom = uoms.get(r['uom_name'].strip().lower())
    if not uom:
        errors.append((sku, 'UdM no encontrada: %r' % r['uom_name']))
        continue

    categ = CAT.browse(r['categ_id']).exists()
    if not categ:
        errors.append((sku, 'Categoría id=%s no existe' % r['categ_id']))
        continue

    tag_ids = []
    if r.get('tag'):
        tk = r['tag'].strip().lower()
        trec = tags.get(tk)
        if not trec:
            trec = TAG.create({'name': r['tag'].strip()})
            tags[tk] = trec
            created_tags.append(trec.name)
        tag_ids = [(6, 0, [trec.id])]

    vals = {
        'default_code': sku,
        'name': r['name'],
        'type': r['type'],
        'is_storable': r['is_storable'],
        'sale_ok': r['sale_ok'],
        'purchase_ok': r['purchase_ok'],
        'categ_id': categ.id,
        'uom_id': uom.id,
        'company_id': False,  # Compartido entre BETON SRL y 99
    }
    if tag_ids:
        vals['product_tag_ids'] = tag_ids

    try:
        new_p = PT.create(vals)
        created += 1
        if r['alm_excel'] == 'VACIO':
            print('  [ALTA VACIO] id=%s | %s | storable=%s | sale=%s | purch=%s | uom=%s | categ=%s | %s' % (
                new_p.id, sku, new_p.is_storable, new_p.sale_ok, new_p.purchase_ok,
                uom.name, categ.complete_name, r['name']
            ))
    except Exception as e:
        errors.append((sku, str(e)))

print('\n--- RESUMEN ALTAS ---')
print('  Creados            : %s' % created)
print('  Ya existían (skip) : %s' % skipped_exists)
print('  Etiquetas nuevas   : %s %s' % (len(created_tags), created_tags))
print('  Errores            : %s' % len(errors))
for item in errors[:30]:
    print('  !! ERROR %s: %s' % item)

if DRY_RUN:
    env.cr.rollback()
    print('\n[DRY_RUN=True] Rollback ejecutado. No se modificó la base de datos.')
else:
    if errors:
        env.cr.rollback()
        print('\n[ABORTADO] Hubo errores; se ejecutó rollback. Revisar antes de reintentar.')
    else:
        env.cr.commit()
        print('\n[COMMIT OK] %s productos creados correctamente.' % created)

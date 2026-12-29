# -*- coding: utf-8 -*-
"""Recodifica los 2.387 product.template existentes (SKU 9 chars -> SKU 10 chars).

Uso:
  DRY-RUN (default, hace rollback):
    echo "exec(open('scripts/01_recodificar_skus.py').read())" | odoo-bin shell -d $PGDATABASE --no-http --log-level=warn
  COMMIT REAL:
    DRY_RUN=0 echo "exec(open('scripts/01_recodificar_skus.py').read())" | DRY_RUN=0 odoo-bin shell -d $PGDATABASE --no-http --log-level=warn
"""
import json
import os

DRY_RUN = os.environ.get('DRY_RUN', '1').strip() not in ('0', 'false', 'False', 'no', 'NO')
BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) if '__file__' in globals() else os.path.expanduser('~/tmp/carga_y_recodificacion')
DATA_FILE = os.path.join(BASE_DIR, 'data', 'data_recodificar.json')

print('=' * 100)
print('01 - RECODIFICACIÓN DE SKUs (2.387 productos) | DRY_RUN=%s' % DRY_RUN)
print('=' * 100)
print('Data file: %s' % DATA_FILE)

with open(DATA_FILE, encoding='utf-8') as f:
    rows = json.load(f)

PT = env['product.template']
print('Registros en JSON: %s' % len(rows))

# Pre-chequeo de colisiones contra todos los activos existentes
all_ids = {r[0] for r in rows}
all_new = {r[2] for r in rows}
existing_others = PT.search([('active', '=', True), ('default_code', 'in', list(all_new)), ('id', 'not in', list(all_ids))])
if existing_others:
    print('!! COLISIÓN DETECTADA con productos fuera del mapeo (%s):' % len(existing_others))
    for p in existing_others[:20]:
        print('   id=%s | default_code=%r | name=%r' % (p.id, p.default_code, p.name))
    raise SystemExit('Abortando por colisiones.')

updated = 0
already_ok = 0
missing_id = 0
old_mismatch = []
errors = []

for oid, old_sku, new_sku in rows:
    p = PT.browse(oid).exists()
    if not p:
        missing_id += 1
        print('  !! NO EXISTE id=%s (old=%r -> new=%r)' % (oid, old_sku, new_sku))
        continue
    cur = (p.default_code or '').strip()
    if cur == new_sku:
        already_ok += 1
        continue
    if cur != old_sku:
        old_mismatch.append((oid, old_sku, cur, new_sku, p.name))
        continue
    try:
        p.write({'default_code': new_sku})
        updated += 1
    except Exception as e:
        errors.append((oid, old_sku, new_sku, str(e)))

print('\n--- RESUMEN RECODIFICACIÓN ---')
print('  Actualizados       : %s' % updated)
print('  Ya tenían SKU nuevo: %s' % already_ok)
print('  ID inexistente     : %s' % missing_id)
print('  old_sku distinto   : %s' % len(old_mismatch))
print('  Errores al escribir: %s' % len(errors))

for item in old_mismatch[:20]:
    print('  !! MISMATCH id=%s | esperado=%r | actual=%r | nuevo=%r | %s' % item)
for item in errors[:20]:
    print('  !! ERROR id=%s (%s -> %s): %s' % item)

# Verificación final de los 2 casos ARENA GRUESA
print('\n--- CHECK ARENA GRUESA ---')
for oid in (4832, 6114):
    p = PT.browse(oid).exists()
    if p:
        print('  id=%s | default_code=%r | uom=%s | name=%r' % (p.id, p.default_code, p.uom_id.name, p.name))

if DRY_RUN:
    env.cr.rollback()
    print('\n[DRY_RUN=True] Rollback ejecutado. No se modificó la base de datos.')
else:
    if missing_id or old_mismatch or errors:
        env.cr.rollback()
        print('\n[ABORTADO] Hubo incidencias; se ejecutó rollback. Revisar antes de reintentar.')
    else:
        env.cr.commit()
        print('\n[COMMIT OK] %s productos recodificados correctamente.' % updated)

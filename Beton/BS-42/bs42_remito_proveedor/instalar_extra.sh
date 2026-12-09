#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/bs42_remito_proveedor
mkdir -p ~/tmp/bs42_remito_proveedor/scripts && cd ~/tmp/bs42_remito_proveedor
cat > ~/tmp/bs42_remito_proveedor/scripts/02_auditoria_picking_y_vistas.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 02 - Auditoría de Tipos de Operación (Recepciones/Entregas), campo nativo y vistas Studio
# SOLO LECTURA (cierra con rollback).

company = get_company()
h('02 - AUDITORÍA DE TIPOS DE OPERACIÓN Y VISTAS DE REMITO (%s)' % company.name)

sub('1. Compañías en la base')
for c in env['res.company'].search([]):
    dump(c, prefixes=['l10n_ar_'], names=['name', 'country_code', 'vat'])

sub('2. Tipos de Operación de Inventario (stock.picking.type) de %s' % company.name)
ptypes = env['stock.picking.type'].with_context(active_test=False).search([
    '|', ('company_id', '=', company.id), ('company_id', '=', False)
], order='company_id, sequence, id')
for pt in ptypes:
    sub('Picking Type: %s (id=%s, code=%s, active=%s)' % (pt.display_name, pt.id, pt.code, pt.active))
    dump(
        pt,
        prefixes=['l10n_ar_', 'voucher', 'book', 'x_studio_'],
        names=['name', 'code', 'sequence_code', 'warehouse_id', 'company_id', 'show_operations'],
    )

sub('3. Definición en BD (ir.model.fields) de campos de remito en stock.picking')
f_records = env['ir.model.fields'].search([
    ('model', '=', 'stock.picking'),
    '|', '|',
    ('name', 'ilike', 'delivery_guide'),
    ('name', 'ilike', 'voucher'),
    ('name', 'ilike', 'remito'),
])
for frec in f_records:
    print('  Campo %-38s ttype=%-10s state=%-8s readonly=%-5s store=%-5s write_uid=%s (%s)' % (
        frec.name, frec.ttype, frec.state, frec.readonly, frec.store,
        frec.write_uid.display_name, frec.write_date
    ))

sub('4. Vistas de stock.picking y stock.picking.type que tocan remitos o Studio')
views = env['ir.ui.view'].with_context(active_test=False).search([
    ('model', 'in', ['stock.picking', 'stock.picking.type']),
    '|', '|', '|',
    ('arch_db', 'ilike', 'l10n_ar_delivery_guide_number'),
    ('arch_db', 'ilike', 'voucher'),
    ('name', 'ilike', 'studio'),
    ('key', 'ilike', 'studio'),
], order='model, priority, id')

if not views:
    print('  (No se encontraron vistas coincidentes)')
for v in views:
    sub('[Vista id=%s] model=%s active=%s priority=%s name=%s xml_id=%s' % (
        v.id, v.model, v.active, v.priority, v.name, v.xml_id
    ))
    print('  inherit_id: %s (id=%s)' % (v.inherit_id.display_name, v.inherit_id.id) if v.inherit_id else '  inherit_id: False')
    print('  write_uid : %s (%s)' % (v.write_uid.display_name, v.write_date))
    print(v.arch_db)

sub('5. Últimas 5 recepciones (incoming) para ver datos actuales')
pickings = env['stock.picking'].search([
    ('company_id', '=', company.id),
    ('picking_type_code', '=', 'incoming'),
], order='id desc', limit=5)
for pk in pickings:
    sub('Picking %s (id=%s, state=%s)' % (pk.name, pk.id, pk.state))
    dump(
        pk,
        prefixes=['l10n_ar_', 'voucher', 'x_studio_'],
        names=['name', 'partner_id', 'origin', 'picking_type_id', 'state', 'scheduled_date', 'date_done'],
    )

env.cr.rollback()
print('\n[ROLLBACK OK] Auditoría finalizada sin cambios.')
__EOF_AUDIT__
cat > ~/tmp/bs42_remito_proveedor/scripts/05_codigo_fuente_l10n_ar_stock.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 05 - Inspección completa del código fuente de l10n_ar_stock y overrides en el servidor
# Explica exactamente por qué l10n_ar_delivery_guide_number es readonly, cómo se habilita
# y por qué al escribirle un valor aparece el botón "Enviar Remito" (Send Delivery Guide) / PDFs.
# SOLO LECTURA (cierra con rollback).

h('05 - CÓDIGO FUENTE Y CIRCUITO INTERNO DE l10n_ar_stock (SOLO LECTURA)')

disk_manifests = scan_disk_manifests()
mod_info = disk_manifests.get('l10n_ar_stock')

sub('1. Ubicación de l10n_ar_stock en disco')
if not mod_info:
    print('  !! No se encontró l10n_ar_stock en scan_disk_manifests()')
else:
    mod_path = mod_info['path']
    print('  Path    : %s' % mod_path)
    print('  Version : %s' % mod_info.get('version'))
    print('  Depends : %s' % mod_info.get('depends'))

    sub('2. Todos los archivos .py y .xml de l10n_ar_stock (código completo)')
    for root, dirs, files in os.walk(mod_path):
        dirs[:] = sorted(d for d in dirs if d not in ('__pycache__', 'i18n', 'static'))
        for fname in sorted(files):
            if fname.endswith(('.py', '.xml')):
                fpath = os.path.join(root, fname)
                rel = os.path.relpath(fpath, mod_path)
                sub('ARCHIVO: l10n_ar_stock/%s' % rel)
                try:
                    with open(fpath, 'r', encoding='utf-8', errors='replace') as fh:
                        print(fh.read())
                except Exception as exc:
                    print('  <Error leyendo %s: %s>' % (fpath, exc))

sub('3. Búsqueda de overrides sobre l10n_ar_delivery_guide en enterprise y src/user')
search_roots = ['/home/odoo/src/enterprise', os.path.expanduser('~/src/user')]
terms = (
    'l10n_ar_delivery_guide',
    'l10n_ar_allow_generate_delivery_guide',
    'l10n_ar_allow_send_delivery_guide',
    'l10n_ar_action_create_delivery_guide',
    'l10n_ar_action_send_delivery_guide',
)
hits_found = 0
for sroot in search_roots:
    if not os.path.isdir(sroot):
        continue
    for root, dirs, files in os.walk(sroot):
        dirs[:] = [d for d in dirs if d not in ('.git', '__pycache__', 'i18n')]
        for fname in sorted(files):
            if not fname.endswith(('.py', '.xml')):
                continue
            fpath = os.path.join(root, fname)
            try:
                with open(fpath, 'r', encoding='utf-8', errors='replace') as fh:
                    content = fh.read()
                matched = [t for t in terms if t in content]
                if matched:
                    hits_found += 1
                    sub('OVERRIDE / REFERENCIA en %s (matches=%s)' % (fpath, matched))
                    print(content)
            except Exception:
                pass
if not hits_found:
    print('  Ningún otro módulo en enterprise ni en ~/src/user toca esos campos/métodos.')

sub('4. Metadatos ORM en memoria de los campos l10n_ar_* en stock.picking')
sp_fields = env['stock.picking']._fields
for fname in sorted(sp_fields):
    if fname.startswith('l10n_ar'):
        fobj = sp_fields[fname]
        print('  - %-42s type=%-10s readonly=%-5s store=%-5s compute=%-45s depends=%s' % (
            fname,
            fobj.type,
            fobj.readonly,
            fobj.store,
            getattr(fobj, 'compute', None),
            getattr(fobj, 'depends', None),
        ))

sub('5. MRO y código en memoria de métodos de remito en stock.picking')
candidate_methods = [
    m for m in dir(env['stock.picking'])
    if 'delivery_guide' in m or ('l10n_ar' in m and not m.startswith('__'))
]
method_sources('stock.picking', sorted(candidate_methods), only_custom=False)

env.cr.rollback()
print('\n[ROLLBACK OK] Inspección de código finalizada sin tocar la base de datos.')
__EOF_AUDIT__
chmod +x ~/tmp/bs42_remito_proveedor/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/bs42_remito_proveedor:'; ls -R ~/tmp/bs42_remito_proveedor | head -50

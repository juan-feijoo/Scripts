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

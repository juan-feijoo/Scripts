# -*- coding: utf-8 -*-
# 05 - Inspección de soporte de padrones en l10n_ar_tax (Jujuy / Salta / etc.)
import inspect

h('05 - SOPORTE DE PADRONES EN l10n_ar_tax 19.0')
if 'res.company.jurisdiction.padron' in env:
    M = env['res.company.jurisdiction.padron']
    sub('Campos de res.company.jurisdiction.padron')
    for fname in sorted(M._fields):
        f = M._fields[fname]
        extra = ''
        if f.type == 'selection':
            extra = ' selection=%s' % (f.selection(M) if callable(f.selection) else f.selection)
        print('  %-35s %-15s%s' % (fname, f.type, extra))

    sub('Métodos de res.company.jurisdiction.padron (código en /src/user/)')
    for name in sorted(dir(M)):
        if any(k in name.lower() for k in ('padron', 'jujuy', 'salta', 'arba', 'agip', 'tucuman', 'santa', 'misiones', 'cordoba', 'import', 'download', 'descar', 'fetch', 'aliquot', 'get_')):
            attr = getattr(type(M), name, None)
            if callable(attr) and not name.startswith('__'):
                try:
                    path = (inspect.getsourcefile(attr) or '?').replace('\\', '/')
                except Exception:
                    path = '?'
                if '/src/user/' in path:
                    print('  %s  (%s)' % (name, path))
    sub('Jurisdicciones mencionadas en código de l10n_ar_tax')
    try:
        src_path = inspect.getsourcefile(type(M)).replace('\\', '/')
        print('Archivo principal:', src_path)
        import os
        base_dir = os.path.dirname(src_path)
        for fn in sorted(os.listdir(base_dir)):
            if fn.endswith('.py'):
                full = os.path.join(base_dir, fn)
                txt = open(full, encoding='utf-8', errors='ignore').read()
                hits = [w for w in ('jujuy', 'salta', 'arba', 'agip', 'tucuman', 'santa_fe', 'santafe', 'misiones', 'cordoba', 'entre_rios', 'mendoza', 'chaco', 'suss') if w in txt.lower()]
                if hits:
                    print('  %-40s -> %s' % (fn, ', '.join(hits)))
    except Exception as e:
        print('Error leyendo directorio:', e)
else:
    print('Modelo res.company.jurisdiction.padron NO existe')

sub('Escalas de Ganancias (l10n_ar.earnings.scale)')
if 'l10n_ar.earnings.scale' in env:
    for sc in env['l10n_ar.earnings.scale'].search([]):
        print('  id=%s | %s' % (sc.id, sc.display_name))
        for f in sorted(sc._fields):
            if f in ('name', 'line_ids', 'l10n_ar_code'):
                print('    %s: %s' % (f, fmt(sc, f)))

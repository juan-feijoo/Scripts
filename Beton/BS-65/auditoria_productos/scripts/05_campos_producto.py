# -*- coding: utf-8 -*-

h('05 - ESQUEMA DE CAMPOS RELEVANTES EN product.template (SOLO LECTURA)')

PT = env['product.template']
keywords = ('uom', 'type', 'storable', 'track', 'expir', 'life', 'use_time', 'removal', 'alert', 'tag', 'categ', 'default_code', 'barcode', 'company')

sub('Campos estándar que coinciden con palabras clave')
for fname in sorted(PT._fields):
    if fname.startswith('x_'):
        continue
    if any(k in fname for k in keywords):
        f = PT._fields[fname]
        extra = ''
        if f.type == 'selection':
            try:
                extra = ' sel=%s' % f.selection
            except Exception:
                pass
        elif f.type in ('many2one', 'many2many', 'one2many'):
            extra = ' rel=%s' % f.comodel_name
        print('  %-35s %-12s%s' % (fname, f.type, extra))

sub('Campos custom (x_*) en product.template')
custom = [fn for fn in sorted(PT._fields) if fn.startswith('x_')]
print('Total x_*: %s' % len(custom))
for fn in custom:
    f = PT._fields[fn]
    print('  %-35s %-12s label=%r' % (fn, f.type, f.string))

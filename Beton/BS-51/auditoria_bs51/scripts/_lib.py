# -*- coding: utf-8 -*-
# Helpers comunes. Se ejecuta dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
import html
import inspect
import os
import re
import traceback
import unicodedata

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', 'bet')   # búsqueda sin acentos sobre res.company.name


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def norm_str(val):
    s = unicodedata.normalize('NFKD', val or '')
    return ''.join(c for c in s if not unicodedata.combining(c)).lower().strip()


def fmt(rec, fname, max_len=None):
    field = rec._fields[fname]
    try:
        val = rec[fname]
    except Exception as e:
        return '<error leyendo: %s>' % e
    if field.type == 'binary':
        return '<binario vacío>' if not val else '<binario %s bytes>' % len(val)
    if field.type == 'many2one':
        return '%s (id=%s)' % (val.display_name, val.id) if val else False
    if field.type in ('one2many', 'many2many'):
        if not val:
            return '[]'
        items = ', '.join('%s(id=%s)' % (r.display_name, r.id) for r in val[:25])
        return '%s registros: %s%s' % (len(val), items, ' ...' if len(val) > 25 else '')
    if max_len and isinstance(val, str) and len(val) > max_len:
        return val[:max_len] + '... <truncado, %s chars>' % len(val)
    return val


def dump(rec, prefixes=None, names=None, max_len=300, full=None):
    """Imprime campos de `rec` cuyo nombre está en `names` o empieza con algún `prefixes`
    (prefixes=[''] = todos). Campos en `full` sin truncar. Ignora nombres inexistentes."""
    full = full or []
    for fname in sorted(rec._fields):
        if (names and fname in names) or (prefixes and fname.startswith(tuple(prefixes))):
            print('  %-45s %s' % (fname, fmt(rec, fname, None if fname in full else max_len)))


def strip_html(s):
    return html.unescape(re.sub(r'<[^>]+>', ' ', s or '')).strip()


def get_company(name=None):
    target = norm_str(name or COMPANY_NAME)
    all_companies = env['res.company'].with_context(active_test=False).search([], order='id')
    if not target:
        return env.company
    matches = all_companies.filtered(lambda c: target in norm_str(c.name))
    if not matches:
        print('!! No se encontró compañía con %r. Disponibles: %s' % (
            target, [(c.id, c.name) for c in all_companies]))
        return env.company
    if len(matches) > 1:
        print('!! Varias compañías coinciden con %r, uso la primera: %s' % (
            target, [(c.id, c.name) for c in matches]))
    return matches[0]


def company_domain(model, company, include_shared=False):
    fields = env[model]._fields
    if 'company_id' in fields:
        return [('company_id', 'in', [company.id, False])] if include_shared else [('company_id', '=', company.id)]
    if 'company_ids' in fields:
        return [('company_ids', 'in', [company.id])]
    return []


def safe(fn, *args, **kwargs):
    """Ejecuta fn y, si falla, imprime el traceback y devuelve None (el script sigue)."""
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None


def has_field(model, fname):
    return fname in env[model]._fields


def method_sources(model, methods, only_custom=True):
    """Para cada método, lista qué módulos lo definen (MRO) e imprime la fuente de los no core."""
    if model not in env:
        print('  (modelo %s no instalado)' % model)
        return
    cls = type(env[model])
    for meth in methods:
        definers = [k for k in cls.__mro__ if meth in k.__dict__]
        if not definers:
            continue
        sub('%s.%s' % (model, meth))
        for k in definers:
            fn = k.__dict__[meth]
            try:
                path = (inspect.getsourcefile(fn) or '?').replace('\\', '/')
            except Exception:
                path = '?'
            print('  definido en: %s  (%s)' % (k.__module__, path))
            custom = '/src/user/' in path
            if not only_custom or custom:
                try:
                    print('    ' + inspect.getsource(fn).replace('\n', '\n    '))
                except Exception as e:
                    print('    <sin fuente: %s>' % e)

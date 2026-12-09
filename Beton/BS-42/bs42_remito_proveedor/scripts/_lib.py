# -*- coding: utf-8 -*-
# Helpers comunes. Se ejecuta dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
import ast
import base64
import html
import inspect
import os
import re
import traceback

import odoo

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA (editables por variable de entorno sin tocar archivo)
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', 'BETON')  # ilike sobre res.company.name
DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')
TARGET_MODULES = [
    m.strip()
    for m in os.environ.get('MODULES', 'stock_voucher').split(',')
    if m.strip()
]
VOUCHER_REQUIRED = os.environ.get('VOUCHER_REQUIRED', '1').strip().lower() not in ('0', 'false', 'no')
HIDE_NATIVE_GUIDE_NON_OUTGOING = (
    os.environ.get('HIDE_NATIVE_GUIDE', '1').strip().lower() not in ('0', 'false', 'no')
)

# Mapa de ayuda por si falta algún submódulo OCA / ADHOC en Odoo.sh
KNOWN_REPO_HINTS = {
    'web_ir_actions_act_multi': 'https://github.com/OCA/web.git (rama correspondiente a la versión del build)',
    'web_responsive': 'https://github.com/OCA/web.git',
    'web_dialog_size': 'https://github.com/OCA/web.git',
    'stock_voucher': 'https://github.com/ingadhoc/stock.git',
    'stock_ux': 'https://github.com/ingadhoc/stock.git',
    'stock_Picking_invoice_link': 'https://github.com/OCA/stock-logistics-workflow.git',
    'l10n_ar_stock_ux': 'https://github.com/ingadhoc/argentina-sale.git',
    'l10n_ar_sale': 'https://github.com/ingadhoc/argentina-sale.git',
    'purchase_stock_ux': 'https://github.com/ingadhoc/purchase.git',
    'purchase_ux': 'https://github.com/ingadhoc/purchase.git',
    'sale_ux': 'https://github.com/ingadhoc/sale.git',
    'account_ux': 'https://github.com/ingadhoc/account-financial-tools.git',
    'l10n_ar_ux': 'https://github.com/ingadhoc/odoo-argentina-ce.git',
    'l10n_ar_edi_ux': 'https://github.com/ingadhoc/odoo-argentina-ce.git',
    'base_ux': 'https://github.com/ingadhoc/miscellaneous.git',
    'report_aeroo': 'https://github.com/ingadhoc/aeroo_reports.git',
}


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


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
        items = ', '.join('%s(id=%s)' % (r.display_name, r.id) for r in val[:20])
        return '%s registros: %s%s' % (len(val), items, ' ...' if len(val) > 20 else '')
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
    name = name or COMPANY_NAME
    companies = env['res.company'].search([('name', 'ilike', name)]) if name else env.company
    if not companies:
        print('!! No se encontró compañía ilike %r, usando env.company=%s' % (name, env.company.name))
        return env.company
    if len(companies) > 1:
        print('!! Varias compañías coinciden, uso la primera: %s' % companies.mapped('name'))
    return companies[0]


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


def chatter(record):
    """Mensajes + tracking de un registro (quién cambió qué y cuándo)."""
    msgs = env['mail.message'].search([('model', '=', record._name), ('res_id', '=', record.id)], order='date, id')
    for msg in msgs:
        print('  [%s] id=%s tipo=%s autor=%s subtype=%s' % (msg.date, msg.id, msg.message_type,
                                                            msg.author_id.display_name, msg.subtype_id.name))
        body = strip_html(msg.body)
        if body:
            print('      cuerpo: %s' % body[:2000])
        for t in msg.tracking_value_ids:
            fname = t.field_id.name if 'field_id' in t._fields else '?'
            old = t.old_value_char or t.old_value_integer or t.old_value_float or t.old_value_datetime
            new = t.new_value_char or t.new_value_integer or t.new_value_float or t.new_value_datetime
            print('      tracking: %s: %r -> %r' % (fname, old, new))


def method_sources(model, methods, only_custom=True):
    """Para cada método, lista qué módulos lo definen (MRO) e imprime la fuente de los no core."""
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


def scan_disk_manifests():
    """Escanea todos los addons-path activos en Odoo y devuelve dict {module_name: info}."""
    found = {}
    paths = list(getattr(odoo.addons, '__path__', []))
    user_dir = os.path.expanduser('~/src/user')
    if os.path.isdir(user_dir) and user_dir not in paths:
        paths.append(user_dir)
    for base_path in paths:
        if not os.path.isdir(base_path):
            continue
        for entry in sorted(os.listdir(base_path)):
            mod_dir = os.path.join(base_path, entry)
            manifest_file = os.path.join(mod_dir, '__manifest__.py')
            if os.path.isdir(mod_dir) and os.path.isfile(manifest_file):
                if entry in found:
                    continue
                try:
                    with open(manifest_file, 'r', encoding='utf-8') as fh:
                        data = ast.literal_eval(fh.read())
                    found[entry] = {
                        'path': mod_dir,
                        'version': data.get('version', ''),
                        'depends': data.get('depends', []) or [],
                        'external_dependencies': data.get('external_dependencies', {}) or {},
                        'installable': data.get('installable', True),
                        'auto_install': data.get('auto_install', False),
                        'author': data.get('author', ''),
                    }
                except Exception as exc:
                    found[entry] = {
                        'path': mod_dir,
                        'error': str(exc),
                        'depends': [],
                        'external_dependencies': {},
                        'installable': False,
                    }
    return found


def resolve_dep_tree(root_modules, disk_manifests):
    """Resuelve recursivamente todas las dependencias de `root_modules` usando `disk_manifests`."""
    visited = []
    missing = []
    edges = {}

    def _visit(mod_name, required_by=None):
        if mod_name in visited:
            return
        visited.append(mod_name)
        info = disk_manifests.get(mod_name)
        if not info:
            missing.append((mod_name, required_by))
            return
        if not info.get('installable', True):
            missing.append((mod_name, '%s [installable=False en manifest]' % (required_by or 'target')))
            return
        deps = info.get('depends', [])
        edges[mod_name] = deps
        for dep in deps:
            _visit(dep, required_by=mod_name)

    for rm in root_modules:
        _visit(rm, required_by='TARGET_MODULES')
    return visited, missing, edges

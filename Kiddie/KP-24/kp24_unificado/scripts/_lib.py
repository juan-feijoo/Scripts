# -*- coding: utf-8 -*-
# Helpers comunes para KP-24 Unificado (Odoo 17/18/19 Enterprise - Odoo.sh).
# Se ejecuta dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
import gc
import gzip
import inspect
import json
import os
import re
import traceback

BASE_DIR = os.environ.get('KP24_BASE_DIR', os.path.abspath(os.path.join(os.getcwd())))
SNAPSHOT_PATH = os.environ.get(
    'EXCEL_SNAPSHOT',
    os.path.join(BASE_DIR, 'data', 'excel_snapshot.json.gz'),
)
COMPANY_NAME = os.environ.get('COMPANY_NAME', '')

# Nombres objetivo acordados para KP-24
NAME_POR_UNIDAD = 'Por Unidad (ARS)'
NAME_POR_BULTO = 'Por Bulto (ARS)'
NAME_POR_VOLUMEN = 'Por Volumen (ARS)'
NAME_30_DIAS = '30 Días (ARS)'
NAME_LICITACION = 'Licitación (ARS)'
NAME_LISTA_5 = 'Lista 5 (ARS)'
NAME_LISTA_6 = 'Lista 6 (ARS)'
NAME_DOLARES = 'Lista de Precios en Dólares (USD)'

# Overrides opcionales por variable de entorno
PL_USD_ID_ENV = int(os.environ.get('PL_USD_ID', '0') or '0')
PL_ARS_UNIDAD_ID_ENV = int(os.environ.get('PL_ARS_UNIDAD_ID', '0') or '0')

_SNAPSHOT_CACHE = None


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def get_dry_run():
    val = os.environ.get('DRY_RUN', '1').strip().lower()
    return val not in ('0', 'false', 'no')


def get_shared_tx():
    """Cuando run_all.sh ejecuta 02..06 en una sola sesión (DRY_RUN=1),
    los scripts intermedios NO hacen rollback/commit individual; el cierre final lo hace."""
    val = os.environ.get('SHARED_TX', '0').strip().lower()
    return val in ('1', 'true', 'yes')


# Códigos omitidos por defecto:
# - 38779: artículo de prueba "QWD" (costoreal=0)
# - 38780..38787: 8 repuestos Húsares (6228..6236) duplicados de [38724..38731] / [38760..38766] ya existentes en Odoo
DEFAULT_SKIP_CODES = {
    '38779',
    '38780', '38781', '38782', '38783', '38784', '38785', '38786', '38787',
}


def get_skip_codes():
    raw = os.environ.get('SKIP_CODES', '').strip()
    if raw.lower() == 'none':
        return set()
    extra = {c.strip() for c in raw.split(',') if c.strip()}
    return set(DEFAULT_SKIP_CODES) | extra


def env_flag(name, default='0'):
    val = os.environ.get(name, default).strip().lower()
    return val in ('1', 'true', 'yes')


def has_field(model, fname):
    return fname in env[model]._fields


def g(rec, fname, default='N/A'):
    return rec[fname] if fname in rec._fields else default


def safe(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None


def limpiar_memoria(env):
    try:
        env.flush_all()
    except Exception:
        pass
    try:
        env.invalidate_all()
    except Exception:
        try:
            env.cache.clear()
        except Exception:
            pass
    gc.collect()


def get_company(env, name=None):
    name = name if name is not None else COMPANY_NAME
    if name:
        comps = env['res.company'].search([('name', 'ilike', name)])
        if comps:
            return comps[0]
        print('  [AVISO] No se encontró compañía ilike %r; usando env.company (%s)' % (name, env.company.name))
    return env.company


def load_excel_snapshot(path=None):
    """Carga data/excel_snapshot.json.gz y devuelve (meta_dict, list_of_product_dicts, proveedores_dict)."""
    global _SNAPSHOT_CACHE
    if _SNAPSHOT_CACHE is not None and path is None:
        return _SNAPSHOT_CACHE
    snap_path = path or SNAPSHOT_PATH
    if not os.path.exists(snap_path):
        # Intentar rutas alternativas relativas al CWD
        for cand in (
            os.path.join('data', 'excel_snapshot.json.gz'),
            os.path.expanduser('~/tmp/kp24_unificado/data/excel_snapshot.json.gz'),
        ):
            if os.path.exists(cand):
                snap_path = cand
                break
    if not os.path.exists(snap_path):
        raise FileNotFoundError(
            'No se encontró el snapshot del Excel en %r. Verificar data/excel_snapshot.json.gz.' % snap_path
        )
    with gzip.open(snap_path, 'rt', encoding='utf-8') as f:
        raw = json.load(f)
    schema = raw['schema']
    products = [dict(zip(schema, row)) for row in raw['products']]
    meta = {
        'source_file': raw.get('source_file'),
        'generated_at': raw.get('generated_at'),
        'counts': raw.get('counts', {}),
        'path': snap_path,
    }
    res = (meta, products, raw.get('proveedores', {}))
    if path is None:
        _SNAPSHOT_CACHE = res
    return res


def normalize_code(val):
    if val is None or val is False:
        return ''
    return str(val).strip()


def normalize_vat(val):
    if not val:
        return ''
    return re.sub(r'\D+', '', str(val))


def get_active_langs(env):
    return env['res.lang'].search([('active', '=', True)])


def set_pricelist_name_all_langs(env, pricelist, new_name):
    langs = get_active_langs(env)
    if not langs:
        pricelist.write({'name': new_name})
        return
    for lang in langs:
        pricelist.with_context(lang=lang.code).write({'name': new_name})


def get_all_translated_names(env, rec):
    langs = get_active_langs(env)
    names = set()
    if rec.name:
        names.add(rec.name.strip().lower())
    for lang in langs:
        val = rec.with_context(lang=lang.code).name
        if val:
            names.add(val.strip().lower())
    return names


def resolve_kiddie_pricelists(env):
    """Clasifica todas las listas de precios (activas e inactivas) sin colisiones de subcadenas."""
    Pricelist = env['product.pricelist'].with_context(active_test=False)
    all_pls = Pricelist.search([], order='id asc')

    res = {
        'all': all_pls,
        'publico_old': None,
        'mayorista_old': None,
        'desglose': None,
        'por_unidad': None,
        'por_bulto': None,
        'por_volumen': None,
        '30_dias': None,
        'licitacion': None,
        'lista_5': None,
        'lista_6': None,
        'dolares': None,
        'dolares_extra': [],
        'combinadas_old': [],
        'other': [],
    }

    exact_unidad = {'por unidad (ars)', 'por unidad', 'x unidad', 'x unidad (ars)'}
    exact_bulto = {'por bulto (ars)', 'por bulto', 'x bulto', 'x bulto (ars)'}
    exact_volumen = {'por volumen (ars)', 'por volumen', 'x volumen', 'x volumen (ars)'}
    exact_publico = {
        'público (ars)', 'publico (ars)', 'público', 'publico',
        'public pricelist', 'lista de precios pública',
        'lista predeterminada - minorista 1 (ars)',
    }
    exact_mayorista = {'mayorista (ars)', 'mayorista'}

    # Si el usuario forzó IDs por env
    if PL_ARS_UNIDAD_ID_ENV:
        forced = Pricelist.browse(PL_ARS_UNIDAD_ID_ENV).exists()
        if forced:
            res['por_unidad'] = forced
    if PL_USD_ID_ENV:
        forced_u = Pricelist.browse(PL_USD_ID_ENV).exists()
        if forced_u:
            res['dolares'] = forced_u

    for pl in all_pls:
        names = get_all_translated_names(env, pl)
        if res['por_unidad'] and pl.id == res['por_unidad'].id:
            continue
        if res['dolares'] and pl.id == res['dolares'].id:
            continue

        has_desglose = any('desglose' in n for n in names)
        has_combinada = any(('usd al' in n) or ('combinad' in n) for n in names)

        if has_combinada:
            res['combinadas_old'].append(pl)
            continue

        if has_desglose and not res['desglose']:
            res['desglose'] = pl
            continue

        if (names & exact_unidad) and not res['por_unidad']:
            res['por_unidad'] = pl
            continue

        if (names & exact_bulto) and not res['por_bulto']:
            res['por_bulto'] = pl
            continue

        if (names & exact_volumen) and not res['por_volumen']:
            res['por_volumen'] = pl
            continue

        if (names & exact_publico) and not res['publico_old']:
            res['publico_old'] = pl
            continue

        if (names & exact_mayorista) and not res['mayorista_old']:
            res['mayorista_old'] = pl
            continue

        if any('30 días' in n or '30 dias' in n for n in names) and not res['30_dias']:
            res['30_dias'] = pl
            continue

        if any('licitación' in n or 'licitacion' in n for n in names) and not res['licitacion']:
            res['licitacion'] = pl
            continue

        if any('lista 5' in n for n in names) and not res['lista_5']:
            res['lista_5'] = pl
            continue

        if any('lista 6' in n for n in names) and not res['lista_6']:
            res['lista_6'] = pl
            continue

        if pl.currency_id.name == 'USD' or any('dólares' in n or 'dolares' in n for n in names):
            # Preferir ID 4 o nombre 'lista de precios en dólares (usd)'
            if not res['dolares']:
                res['dolares'] = pl
            else:
                res['dolares_extra'].append(pl)
            continue

        res['other'].append(pl)

    # Si hay varias listas USD y no se forzó ID, preferir la que tiene id=4 o 'lista de precios en dólares'
    if not PL_USD_ID_ENV and res['dolares'] and res['dolares_extra']:
        cands = [res['dolares']] + res['dolares_extra']
        preferred = None
        for c in cands:
            if c.id == 4 and c.currency_id.name == 'USD':
                preferred = c
                break
        if not preferred:
            for c in cands:
                names = get_all_translated_names(env, c)
                if any('lista de precios en dólares' in n or 'lista de precios en dolares' in n for n in names):
                    preferred = c
                    break
        if preferred:
            res['dolares'] = preferred
            res['dolares_extra'] = [c for c in cands if c.id != preferred.id]

    return res


def find_partners_with_pricelist(env, pricelist_id):
    """Busca contactos con lista asignada explícitamente (Odoo 19: specific_property_product_pricelist)."""
    Partner = env['res.partner'].with_context(active_test=False)
    for fname in ('specific_property_product_pricelist', 'property_product_pricelist'):
        if fname in Partner._fields:
            fobj = Partner._fields[fname]
            if getattr(fobj, 'store', False) or getattr(fobj, 'search', None):
                try:
                    with env.cr.savepoint():
                        return Partner.search([(fname, '=', pricelist_id)])
                except Exception:
                    continue
    all_partners = Partner.search([])
    return all_partners.filtered(
        lambda p: p.property_product_pricelist and p.property_product_pricelist.id == pricelist_id
    )


def get_partner_pricelist_field(env):
    Partner = env['res.partner']
    if 'specific_property_product_pricelist' in Partner._fields:
        return 'specific_property_product_pricelist'
    return 'property_product_pricelist'


def calc_pricelist_price(pricelist, variant, qty=1.0, uom=None, currency=None, date=None):
    """Evalúa el precio en Odoo 17/18/19 respetando la firma instalada de _get_product_price."""
    sig = inspect.signature(pricelist._get_product_price)
    has_var_kw = any(p.kind == inspect.Parameter.VAR_KEYWORD for p in sig.parameters.values())
    kwargs = {}
    if uom:
        if 'uom' in sig.parameters or has_var_kw:
            kwargs['uom'] = uom
        elif 'uom_id' in sig.parameters:
            kwargs['uom_id'] = uom.id
    if currency and ('currency' in sig.parameters or has_var_kw):
        kwargs['currency'] = currency
    if date and ('date' in sig.parameters or has_var_kw):
        kwargs['date'] = date
    return pricelist._get_product_price(variant, qty, **kwargs)


def method_sources(env, model, methods, only_custom=False):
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
            is_custom = '/src/user/' in path
            if not only_custom or is_custom:
                try:
                    src = inspect.getsource(fn)
                    lines = src.splitlines()
                    if len(lines) > 120:
                        print('    ' + '\n    '.join(lines[:120]))
                        print('    ... <truncado: %d líneas más>' % (len(lines) - 120))
                    else:
                        print('    ' + '\n    '.join(lines))
                except Exception as e:
                    print('    <sin fuente: %s>' % e)


def finish_tx(env, abort=False, label=''):
    """Gestiona commit/rollback respetando DRY_RUN y SHARED_TX."""
    dry = get_dry_run()
    shared = get_shared_tx()
    if abort:
        env.cr.rollback()
        print('[ABORTADO] Rollback ejecutado.%s' % ((' ' + label) if label else ''))
        return False
    if shared:
        env.flush_all()
        print('[SHARED_TX] Cambios en transacción abierta para verificación posterior (sin commit todavía).')
        return True
    if dry:
        env.cr.rollback()
        print('[SIMULACIÓN / DRY_RUN=1] Rollback ejecutado. Ningún dato fue modificado.%s' % (
            (' ' + label) if label else ''
        ))
        return True
    env.cr.commit()
    print('[PERSISTIDO / DRY_RUN=0] Commit ejecutado exitosamente.%s' % ((' ' + label) if label else ''))
    return True


def target_margin_for_list(prod, list_key):
    """Devuelve el margen % objetivo según convención KP-24 desde un dict del Excel.
    list_key en ('por_unidad', 'por_bulto', 'por_volumen', '30_dias', 'licitacion', 'lista_5', 'lista_6').
    """
    es_desg = prod['desglose'] == 1
    if list_key == 'por_unidad':
        if es_desg:
            return prod['m7_desg'] if prod['m7_desg'] > 0 else prod['m1_pub']
        return prod['m1_pub']
    if list_key == 'por_bulto':
        return prod['m1_pub'] if es_desg else prod['m2_may']
    if list_key == 'por_volumen':
        return prod['m2_may']
    if list_key == '30_dias':
        return prod['m3_30d']
    if list_key == 'licitacion':
        return prod['m4_lic']
    if list_key == 'lista_5':
        return prod['m5_l5']
    if list_key == 'lista_6':
        return prod['m6_l6']
    raise ValueError('list_key desconocido: %r' % list_key)

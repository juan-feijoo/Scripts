# -*- coding: utf-8 -*-
# Helpers comunes para DIM-34. Se ejecuta dentro de `odoo-bin shell` (`env` ya existe, superusuario).
import json
import os
import traceback

BASE_DIR = os.environ.get('BASE_DIR') or os.path.dirname(os.path.dirname(os.path.abspath(__file__))) if '__file__' in globals() else os.getcwd()
OUT_DIR = os.environ.get('OUT_DIR') or BASE_DIR
DRY_RUN = os.environ.get('DRY_RUN', '1') != '0'

PROVIDER_LABELS = {
    'Abbott': 'Abbott',
    'Britania': 'Britania',
    'Iraola': 'Iraola',
    'Medicatec': 'Medicatec',
    'SistemasAnaliticos': 'Sistemas Analiticos',
    'Tublood': 'Tublood',
    'VanRossum': 'VanRossum',
    'Wiener': 'Wiener',
}


def h(title):
    print('\n' + '=' * 100)
    print(title)
    print('=' * 100)


def sub(title):
    print('\n--- %s %s' % (title, '-' * max(0, 94 - len(title))))


def has_field(model, fname):
    return fname in env[model]._fields


def safe(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except Exception:
        print('  !! ERROR:')
        print('  ' + traceback.format_exc().replace('\n', '\n  '))
        return None


def load_listas_data():
    path = os.path.join(BASE_DIR, 'listas_data.json')
    if not os.path.exists(path):
        raise FileNotFoundError('No se encontró %s' % path)
    with open(path, 'r', encoding='utf-8') as f:
        return json.load(f)


def pricelist_name_provider(sheet_name, currency_name):
    label = PROVIDER_LABELS.get(sheet_name, sheet_name)
    return 'Lista Proveedor - %s (%s)' % (label, currency_name)


def pricelist_name_unified(currency_name):
    return 'Lista Unificada %s' % currency_name

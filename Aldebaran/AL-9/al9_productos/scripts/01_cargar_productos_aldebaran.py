# -*- coding: utf-8 -*-
# 01 - Script unificado: pre-chequeo de entorno/cuentas + carga de categorias y productos
#      para ALDEBARAN ARGENTINA S.A.
#      DRY_RUN=1 (defecto): simula todo y ejecuta env.cr.rollback() (0 cambios en BD).
#      DRY_RUN=0           : aplica y ejecuta env.cr.commit().
import os
from collections import Counter
import odoo

DRY_RUN = os.environ.get('DRY_RUN', '1') != '0'
TARGET_VAT = os.environ.get('TARGET_VAT', '30708947276')
TARGET_COMPANY_NAME = os.environ.get('COMPANY_NAME', 'ALDEBARAN ARGENTINA S.A.')

# Renombres aprobados para resolver los 3 nombres repetidos del Excel
RENAMES_BY_ROW = {
    23: 'Telefono Campamento',              # CAMPAMENTO | 1.2.1.01.009
    108: 'Telefono Oficina',                # SERVICIOS  | 5.1.2.01.006
    24: 'Internet Campamento',              # CAMPAMENTO | 1.2.1.01.009
    107: 'Internet Oficina',                # SERVICIOS  | 5.1.2.01.005
    31: 'Permisos (Licencias y Cateos)',    # CAMPAMENTO | 1.2.1.01.012
    51: 'Permisos (Impacto Ambiental)',     # CAMPAMENTO | 1.2.1.01.021
}

# Productos creados como Servicio pero marcados como candidatos a Bienes (consu)
POSIBLES_BIENES = {
    'Insumos campamento',
    'Insumos perforación',
    'Combustible ciudad',
    'Combustible vehiculos campamento',
    'GOM',
    'Infraestructura insumos',
    'EPP',
    'Ropa de trabajo',
    'B. Uso Rodados',
    'B. Uso Maquinas',
    'B. Uso Muebles',
    'B. Uso Telefono',
    'B. Uso Notebook',
    'B. Uso Tablet',
    'B. Uso Impresora',
    'B. Uso Monitor',
    'Articulos de Limpieza',
    'Viveres Oficina',
    'Comidas Oficina',
    'Repuestos',
    'Insumos para Mantenimiento',
    'Combustible Oficina',
    'Ropa de Trabajo Oficina',
}

h('01 - CARGA UNIFICADA ALDEBARAN ARGENTINA S.A. [MODO=%s]' % (
    'DRY-RUN (ROLLBACK)' if DRY_RUN else 'APLICAR (COMMIT REAL)'
))
print('Odoo release : %s' % getattr(odoo.release, 'version', '?'))
print('Base de datos: %s' % env.cr.dbname)
print('Modo         : %s' % ('DRY_RUN=1 (sin commit)' if DRY_RUN else 'DRY_RUN=0 (CON COMMIT)'))

# 1. Localizar compania objetivo de forma estricta
companies = env['res.company'].search([('vat', '=', TARGET_VAT)])
if not companies:
    companies = env['res.company'].search([('name', 'ilike', TARGET_COMPANY_NAME)])
if len(companies) != 1:
    raise ValueError('Se esperaba exactamente 1 compania Aldebaran, encontradas: %s' % companies.mapped('name'))
company = companies[0]
print('Compania     : %s (id=%s, vat=%s)' % (company.name, company.id, company.vat))

# 2. Indexar y pre-validar plan de cuentas completo antes de escribir nada
Account = env['account.account']
acc_domain = [('company_ids', 'in', [company.id])] if 'company_ids' in Account._fields else [('company_id', '=', company.id)]
accs = Account.with_company(company).search(acc_domain)
acc_by_code = {norm(a.code): a for a in accs if a.code}
print('Cuentas en %s: %s' % (company.name, len(acc_by_code)))

sub('1. Pre-validacion de cuentas del Excel contra el plan de cuentas')
missing_in_odoo = []
for r in EXCEL_ROWS:
    code = norm(r['cuenta'])
    if code and code not in acc_by_code:
        missing_in_odoo.append((r['row'], norm(r['producto']), code, norm(r['desc_cuenta'])))

if missing_in_odoo:
    print('!! ERROR: Faltan %s cuentas en %s. Se aborta sin cambios:' % (len(missing_in_odoo), company.name))
    for row_num, pname, code, desc in missing_in_odoo:
        print('  - Fila %-3s | %s -> %s (%s)' % (row_num, pname, code, desc))
    raise ValueError('Plan de cuentas incompleto en %s' % company.name)
print('OK: 106/106 cuentas con codigo encontradas en %s (1 fila sin cuenta en Excel -> usara default).' % company.name)

# 3. Categorias: reutilizar existentes por nombre exacto (sin usar MANTENIMIENTO OFICINA) y crear faltantes
Pc = env['product.category'].with_company(company)
existing_cats = {norm(c.name).upper(): c for c in Pc.search([])}
cat_map = {}
cats_excel = []
for r in EXCEL_ROWS:
    cname = norm(r['categoria'])
    if cname not in cats_excel:
        cats_excel.append(cname)

sub('2. Categorias de producto (product.category)')
cats_created = 0
for cname in cats_excel:
    key = cname.upper()
    if key in existing_cats:
        cat_map[key] = existing_cats[key]
        print('  [EXISTE] %-28s -> id=%s' % (cname, existing_cats[key].id))
    else:
        c_rec = Pc.create({'name': cname})
        cat_map[key] = c_rec
        cats_created += 1
        print('  [CREADA] %-28s -> id=%s' % (cname, c_rec.id))

# 4. Productos existentes SOLO dentro de ALDEBARAN (company_id = company.id)
Pt = env['product.template'].with_company(company)
existing_alde = Pt.with_context(active_test=False).search([('company_id', '=', company.id)])
existing_by_name = {norm(p.name).lower(): p for p in existing_alde}
print('\nProductos previos en %s: %s' % (company.name, len(existing_alde)))

use_detailed = 'detailed_type' in Pt._fields

sub('3. Carga de las %s filas del Excel' % len(EXCEL_ROWS))
stats = Counter()
marcados_sin_cuenta = []
marcados_posibles_bienes = []
marcados_renombrados = []
marcados_cuenta_no_gasto = []
errores = []

for r in EXCEL_ROWS:
    row_num = r['row']
    raw_name = norm(r['producto'])
    pname = RENAMES_BY_ROW.get(row_num, raw_name)
    cat_name = norm(r['categoria'])
    cat_rec = cat_map[cat_name.upper()]
    code = norm(r['cuenta'])

    if row_num in RENAMES_BY_ROW:
        marcados_renombrados.append((row_num, raw_name, pname, cat_name, code))

    if raw_name in POSIBLES_BIENES or pname in POSIBLES_BIENES:
        marcados_posibles_bienes.append((row_num, pname, cat_name, code))

    acc = acc_by_code.get(code) if code else None
    if acc:
        if acc.account_type != 'expense':
            marcados_cuenta_no_gasto.append((row_num, pname, cat_name, acc.code, acc.name, acc.account_type))
    else:
        marcados_sin_cuenta.append((row_num, pname, cat_name))

    existing = existing_by_name.get(pname.lower())
    if existing:
        stats['ya_existe'] += 1
        exp_now = existing.property_account_expense_id
        print('  [EXISTE] Fila %-3s | id=%-4s | cat=%-24s | cta=%-14s | %s' % (
            row_num, existing.id, existing.categ_id.name, exp_now.code if exp_now else '<DEFAULT>', pname))
        continue

    vals = {
        'name': pname,
        'company_id': company.id,
        'categ_id': cat_rec.id,
        'sale_ok': False,
        'purchase_ok': True,
    }
    if use_detailed:
        vals['detailed_type'] = 'service'
    else:
        vals['type'] = 'service'
    if acc:
        vals['property_account_expense_id'] = acc.id

    prod = safe(Pt.create, vals)
    if not prod:
        errores.append('Fila %s (%s): fallo Pt.create' % (row_num, pname))
        stats['error'] += 1
        continue

    existing_by_name[pname.lower()] = prod
    stats['creado'] += 1
    acc_label = '%s %s' % (acc.code, acc.name) if acc else '<DEFAULT CATEGORIA: %s>' % (
        cat_rec.property_account_expense_categ_id.code if cat_rec.property_account_expense_categ_id else 'False'
    )
    tag = 'CREADO*' if not acc else 'CREADO '
    print('  [%s] Fila %-3s | id=%-4s | cat=%-24s | cta=%-38s | %s' % (
        tag, row_num, prod.id, cat_name, acc_label[:38], pname))

# 5. Reporte de marcados
sub('4. Marcados para seguimiento funcional / contable')
print('\n[A] Creado con cuenta contable por defecto (sin cuenta en Excel): %s' % len(marcados_sin_cuenta))
for row_num, pname, cat_name in marcados_sin_cuenta:
    print('  - Fila %-3s | cat=%-20s | %s' % (row_num, cat_name, pname))

print('\n[B] Renombrados por duplicado en Excel: %s' % len(marcados_renombrados))
for row_num, raw_name, pname, cat_name, code in marcados_renombrados:
    print('  - Fila %-3s | %r -> %r | cat=%s | cta=%s' % (row_num, raw_name, pname, cat_name, code))

print('\n[C] Cargados como Servicio pero candidatos a Bienes (consu): %s' % len(marcados_posibles_bienes))
for row_num, pname, cat_name, code in marcados_posibles_bienes:
    print('  - Fila %-3s | cat=%-20s | cta=%-14s | %s' % (row_num, cat_name, code, pname))

print('\n[D] Cuentas asignadas NO de tipo expense (control contable / account_asset): %s' % len(marcados_cuenta_no_gasto))
for row_num, pname, cat_name, acode, aname, atype in marcados_cuenta_no_gasto:
    print('  - Fila %-3s | type=%-18s | cta=%-14s (%s) | %s' % (row_num, atype, acode, aname[:30], pname))

# 6. Resumen y commit/rollback
sub('5. Resumen y verificacion')
total_alde = Pt.with_context(active_test=False).search_count([('company_id', '=', company.id)])
print('Categorias creadas : %s' % cats_created)
print('Productos creados  : %s' % stats['creado'])
print('Productos ya exist.: %s' % stats['ya_existe'])
print('Errores            : %s' % stats['error'])
print('Total productos en %s (en esta transaccion): %s' % (company.name, total_alde))

if errores:
    print('\n!! ERROR: SE DETECTARON ERRORES -> FORZANDO ROLLBACK !!')
    for e in errores:
        print('  !!', e)
    env.cr.rollback()
elif DRY_RUN:
    env.cr.rollback()
    print('\n>> DRY-RUN COMPLETADO: env.cr.rollback() ejecutado. 0 cambios guardados en BD.')
    print('>> Para aplicar realmente en BD, correr: DRY_RUN=0 bash run_all.sh')
else:
    # Commit explicito requerido cuando DRY_RUN=0 y sin errores
    env.cr.commit()
    total_post = env['product.template'].with_company(company).with_context(active_test=False).search_count([
        ('company_id', '=', company.id)
    ])
    print('\n>> COMMIT EJECUTADO EXITOSAMENTE. Total productos persistidos en %s: %s' % (company.name, total_post))

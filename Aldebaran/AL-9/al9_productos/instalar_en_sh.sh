#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/al9_productos
mkdir -p ~/tmp/al9_productos/scripts && cd ~/tmp/al9_productos
cat > ~/tmp/al9_productos/run_all.sh <<'__EOF_AUDIT__'
#!/bin/bash
# ==============================================================================
# AL-9 - Carga unificada de categorias y productos para ALDEBARAN ARGENTINA S.A.
# ==============================================================================
# COMANDOS PARA EJECUTAR EN ODOO.SH (STAGING / PRODUCCION):
#
# 0) Verificar build ([production/19.0] o [staging/19.0]) y base:
#    whoami; hostname; echo $HOME; echo "PGDATABASE=$PGDATABASE"
#    odoo-bin --version
#    psql -lqt | cut -d'|' -f1 | grep -v '^\s*$'
#
# 1) Pegar el contenido completo de instalar_en_sh.sh en el Shell de Odoo.sh
#
# 2) Normalizar saltos de linea, permisos y verificar MD5:
#    cd ~/tmp/al9_productos && sed -i 's/\r$//' run_all.sh scripts/_lib.py scripts/01_cargar_productos_aldebaran.py && chmod +x run_all.sh && md5sum run_all.sh scripts/_lib.py scripts/01_cargar_productos_aldebaran.py
#
# 3) Prueba de humo:
#    echo "print(env['res.company'].search([]).mapped('name'))" | odoo-bin shell -d $PGDATABASE --no-http --log-level=warn
#
# 4) Correr en MODO DRY-RUN (por defecto, NO guarda cambios, hace rollback):
#    cd ~/tmp/al9_productos && bash run_all.sh
#
# 5) Revisar errores y resumen del DRY-RUN:
#    grep -l "Traceback\|!! ERROR" ~/tmp/al9_productos/resultados_*/*.txt
#    tail -n 80 ~/tmp/al9_productos/resultados_*/01_cargar_productos_aldebaran.txt
#
# 6) Aplicar realmente en BD (CON COMMIT, solo despues de validar el DRY-RUN):
#    cd ~/tmp/al9_productos && DRY_RUN=0 bash run_all.sh
#    (o especificando otra base: DB=nombre_base DRY_RUN=0 bash run_all.sh)
#
# 7) Descargar resultados desde pestana Editor:
#    tmp/al9_productos/al9_productos_AAAAMMDD_HHMMSS.zip -> clic derecho -> Download
#
# 8) Limpieza opcional al finalizar todo:
#    rm -rf ~/tmp/al9_productos
# ==============================================================================
set -u
BASE="$(cd "$(dirname "$0")" && pwd)"
TASK="$(basename "$BASE")"
TS="$(date +%Y%m%d_%H%M%S)"
NAME="resultados_${TS}"
OUT="$BASE/$NAME"
mkdir -p "$OUT"

DB="${DB:-${PGDATABASE:-}}"
DB_ARG=""
if [ -n "$DB" ]; then DB_ARG="-d $DB"; fi

DRY_RUN="${DRY_RUN:-1}"
export DRY_RUN
echo ">> Modo de ejecucion: DRY_RUN=$DRY_RUN (1=simulacion/rollback, 0=commit real)"

# 00 - Entorno
{
  echo "Fecha: $(date)"
  echo "Host: $(hostname)"
  echo "DB: ${DB:-<odoo.conf>}"
  echo "DRY_RUN: $DRY_RUN"
  echo; echo "### odoo-bin --version"; odoo-bin --version 2>&1
  for repo in "$HOME/src/odoo" "$HOME/src/enterprise" "$HOME/src/user"; do
    [ -d "$repo/.git" ] && { echo; echo "### git $repo"; git -C "$repo" log -5 --oneline 2>&1; }
  done
  echo; echo "### src/user"; ls -la "$HOME/src/user" 2>&1
} > "$OUT/00_entorno.txt" 2>&1

# NN - Scripts Python dentro de odoo-bin shell
for f in "$BASE"/scripts/[0-9]*.py; do
  [ -f "$f" ] || continue
  n="$(basename "$f" .py)"
  echo ">> Ejecutando $n (DRY_RUN=$DRY_RUN) ..."
  echo "exec(open('$BASE/scripts/_lib.py').read()); exec(open('$f').read())" \
    | odoo-bin shell $DB_ARG --no-http --log-level=warn > "$OUT/$n.txt" 2>&1
done

# 99 - Logs filtrados (opcional)
if [ -n "${LOG_PATTERN:-}" ]; then
  echo ">> Filtrando logs con /$LOG_PATTERN/ ..."
  {
    echo "### ls $HOME/logs"; ls -la "$HOME/logs" 2>&1
    for lf in "$HOME"/logs/odoo.log*; do
      [ -f "$lf" ] || continue
      echo; echo "########## $lf"
      case "$lf" in
        *.gz) zgrep -iE "$LOG_PATTERN" "$lf" | tail -n 3000 ;;
        *)    grep  -iE "$LOG_PATTERN" "$lf" | tail -n 3000 ;;
      esac
    done
  } > "$OUT/99_logs_odoo.txt" 2>&1
fi

# Zip con python (no depende del binario zip)
python3 -c "import shutil,sys; print(shutil.make_archive(sys.argv[1], 'zip', sys.argv[2], sys.argv[3]))" \
  "$BASE/${TASK}_${TS}" "$BASE" "$NAME"

echo
echo "Listo. Archivos:"; ls -la "$OUT"
echo "Con errores:"; grep -l "Traceback\|!! ERROR" "$OUT"/*.txt 2>/dev/null || echo "  ninguno"
echo "ZIP: $BASE/${TASK}_${TS}.zip  (descargar desde pestaña Editor)"
__EOF_AUDIT__
cat > ~/tmp/al9_productos/scripts/_lib.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# Helpers comunes. Se ejecuta dentro de `odoo-bin shell` (la variable `env` ya existe, superusuario).
import base64
import html
import inspect
import os
import re
import traceback

# ---------------------------------------------------------------------------
# PARÁMETROS DE LA TAREA (editar)
# ---------------------------------------------------------------------------
COMPANY_NAME = os.environ.get('COMPANY_NAME', '')   # ilike sobre res.company.name
# Agregar acá los parámetros propios de la tarea (ids, nombres de documentos, etc.)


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
        print('!! No se encontró compañía ilike %r' % name)
        return env['res.company']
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


def norm(s):
    return ' '.join((s or '').replace('\xa0', ' ').split())


# Datos extraidos de ALDE - Productos Aldebaran.xlsx (hoja: Productos por Cuenta)
EXCEL_ROWS = [{'row': 2,
  'categoria': 'FF',
  'producto': 'FF Javier Robeto',
  'cuenta': '1.1.1.01.004',
  'desc_cuenta': 'FF JAVIER ROBETO'},
 {'row': 3,
  'categoria': 'FF',
  'producto': 'FF Francisco Poodts',
  'cuenta': '1.1.1.01.005',
  'desc_cuenta': 'FF FRANCISCO POODTS'},
 {'row': 4,
  'categoria': 'FF',
  'producto': 'FF Mariano Poodts',
  'cuenta': '1.1.1.01.006',
  'desc_cuenta': 'FF MARIANO POODTS'},
 {'row': 5,
  'categoria': 'FF',
  'producto': 'FF Ramon Molina',
  'cuenta': '1.1.1.01.007',
  'desc_cuenta': 'FF RAMON MOLINA'},
 {'row': 6,
  'categoria': 'FF',
  'producto': 'FF Gustavo Avila',
  'cuenta': '1.1.1.01.008',
  'desc_cuenta': 'FF GUSTAVO AVILA'},
 {'row': 7,
  'categoria': 'FF',
  'producto': 'FF Moira Rothis',
  'cuenta': '1.1.1.01.009',
  'desc_cuenta': 'FF MOIRA ROTHIS'},
 {'row': 8, 'categoria': 'FF', 'producto': 'FF Marcela Dan', 'cuenta': '1.1.1.01.010', 'desc_cuenta': 'FF MARCELA DAN'},
 {'row': 9,
  'categoria': 'FF',
  'producto': 'FF Nelson Caram',
  'cuenta': '1.1.1.01.011',
  'desc_cuenta': 'FF NELSON CARAM'},
 {'row': 10,
  'categoria': 'BANCO',
  'producto': 'Banco Macro ALDE CC $ 312709425429177',
  'cuenta': '1.1.1.02.003',
  'desc_cuenta': 'Banco Macro Cte. Cte.'},
 {'row': 11, 'categoria': 'BANCO', 'producto': 'Banco Macro ALDE U$S 212709612623267', 'cuenta': '', 'desc_cuenta': ''},
 {'row': 12,
  'categoria': 'BANCO',
  'producto': 'ICBC Banco ALDE CC 0830/02103254/07',
  'cuenta': '1.1.1.02.001',
  'desc_cuenta': 'ICBC Banco ALDE CC 0830/02103254/07'},
 {'row': 13,
  'categoria': 'BANCO',
  'producto': 'ICBC Banco ALDE U$S 0830/11107300/98',
  'cuenta': '1.1.1.02.002',
  'desc_cuenta': 'ICBC Banco ALDE U$S 0830/11107300/98'},
 {'row': 14,
  'categoria': 'ANTICIPOS',
  'producto': 'InterCompany Accounts',
  'cuenta': '1.1.4.01.007',
  'desc_cuenta': 'InterCompany Accounts'},
 {'row': 15,
  'categoria': 'ANTICIPOS',
  'producto': 'Anticipos de Sueldos',
  'cuenta': '1.1.4.01.008',
  'desc_cuenta': 'Anticipos de Sueldos'},
 {'row': 16,
  'categoria': 'ANTICIPOS',
  'producto': 'Anticipos a Proveedores',
  'cuenta': '1.1.4.01.014',
  'desc_cuenta': 'Anticipos a Proveedores'},
 {'row': 17,
  'categoria': 'CAMPAMENTO',
  'producto': 'Pasajes avion',
  'cuenta': '1.2.1.01.001',
  'desc_cuenta': 'Viajes Capitalizados'},
 {'row': 18,
  'categoria': 'CAMPAMENTO',
  'producto': 'Insumos campamento',
  'cuenta': '1.2.1.01.002',
  'desc_cuenta': 'Insumos de Campo Capitalizados'},
 {'row': 19,
  'categoria': 'CAMPAMENTO',
  'producto': 'Fletes',
  'cuenta': '1.2.1.01.003',
  'desc_cuenta': 'Apoyo Logístico Capitalizado'},
 {'row': 20,
  'categoria': 'CAMPAMENTO',
  'producto': 'Servicios IT',
  'cuenta': '1.2.1.01.004',
  'desc_cuenta': 'Servicio de Computación Capitalizado'},
 {'row': 21,
  'categoria': 'CAMPAMENTO',
  'producto': 'Contratos temporales capitalizados',
  'cuenta': '1.2.1.01.005',
  'desc_cuenta': 'Personal de Contrato Capitalizado'},
 {'row': 22,
  'categoria': 'CAMPAMENTO',
  'producto': 'Honorarios profesionales capitalizados',
  'cuenta': '1.2.1.01.008',
  'desc_cuenta': 'Honorarios Consultores Capitalizado'},
 {'row': 23,
  'categoria': 'CAMPAMENTO',
  'producto': 'Telefono',
  'cuenta': '1.2.1.01.009',
  'desc_cuenta': 'Comunicaciones Capitalizado'},
 {'row': 24,
  'categoria': 'CAMPAMENTO',
  'producto': 'Internet',
  'cuenta': '1.2.1.01.009',
  'desc_cuenta': 'Comunicaciones Capitalizado'},
 {'row': 25,
  'categoria': 'CAMPAMENTO',
  'producto': 'Alquiler vehiculos campamento',
  'cuenta': '1.2.1.01.010',
  'desc_cuenta': 'Aquiler y Reparación Equipos Pesados Capitalizado'},
 {'row': 26,
  'categoria': 'CAMPAMENTO',
  'producto': 'Alquiler equipos campamento',
  'cuenta': '1.2.1.01.010',
  'desc_cuenta': 'Aquiler y Reparación Equipos Pesados Capitalizado'},
 {'row': 27,
  'categoria': 'CAMPAMENTO',
  'producto': 'Servicio vehiculos',
  'cuenta': '1.2.1.01.011',
  'desc_cuenta': 'Reparación de Vehículos Capitalizado'},
 {'row': 28,
  'categoria': 'CAMPAMENTO',
  'producto': 'Servicio equipos',
  'cuenta': '1.2.1.01.011',
  'desc_cuenta': 'Reparación de Vehículos Capitalizado'},
 {'row': 29,
  'categoria': 'CAMPAMENTO',
  'producto': 'Canon',
  'cuenta': '1.2.1.01.012',
  'desc_cuenta': 'Licencias y Cateos Capitalizado'},
 {'row': 30,
  'categoria': 'CAMPAMENTO',
  'producto': 'Licencias',
  'cuenta': '1.2.1.01.012',
  'desc_cuenta': 'Licencias y Cateos Capitalizado'},
 {'row': 31,
  'categoria': 'CAMPAMENTO',
  'producto': 'Permisos',
  'cuenta': '1.2.1.01.012',
  'desc_cuenta': 'Licencias y Cateos Capitalizado'},
 {'row': 32,
  'categoria': 'CAMPAMENTO',
  'producto': 'Perforación',
  'cuenta': '1.2.1.01.013',
  'desc_cuenta': 'Perforaciones Capitalizado'},
 {'row': 33,
  'categoria': 'CAMPAMENTO',
  'producto': 'Insumos perforación',
  'cuenta': '1.2.1.01.013',
  'desc_cuenta': 'Perforaciones Capitalizado'},
 {'row': 34,
  'categoria': 'CAMPAMENTO',
  'producto': 'Permisos perforación',
  'cuenta': '1.2.1.01.013',
  'desc_cuenta': 'Perforaciones Capitalizado'},
 {'row': 35,
  'categoria': 'CAMPAMENTO',
  'producto': 'Perforación pozos de agua',
  'cuenta': '1.2.1.01.013',
  'desc_cuenta': 'Perforaciones Capitalizado'},
 {'row': 36,
  'categoria': 'CAMPAMENTO',
  'producto': 'Servicio geofisica',
  'cuenta': '1.2.1.01.013',
  'desc_cuenta': 'Perforaciones Capitalizado'},
 {'row': 37,
  'categoria': 'CAMPAMENTO',
  'producto': 'Combustible ciudad',
  'cuenta': '1.2.1.01.014',
  'desc_cuenta': 'Combustibles Capitalizado'},
 {'row': 38,
  'categoria': 'CAMPAMENTO',
  'producto': 'Combustible vehiculos campamento',
  'cuenta': '1.2.1.01.014',
  'desc_cuenta': 'Combustibles Capitalizado'},
 {'row': 39,
  'categoria': 'CAMPAMENTO',
  'producto': 'GOM',
  'cuenta': '1.2.1.01.014',
  'desc_cuenta': 'Combustibles Capitalizado'},
 {'row': 40,
  'categoria': 'CAMPAMENTO',
  'producto': 'Catering campamento',
  'cuenta': '1.2.1.01.015',
  'desc_cuenta': 'Comidas y Víveres Capitalizado'},
 {'row': 41,
  'categoria': 'CAMPAMENTO',
  'producto': 'Comedor San Antonio',
  'cuenta': '1.2.1.01.015',
  'desc_cuenta': 'Comidas y Víveres Capitalizado'},
 {'row': 42,
  'categoria': 'CAMPAMENTO',
  'producto': 'Viandas para viaje',
  'cuenta': '1.2.1.01.015',
  'desc_cuenta': 'Comidas y Víveres Capitalizado'},
 {'row': 43,
  'categoria': 'CAMPAMENTO',
  'producto': 'Infraestructura insumos',
  'cuenta': '1.2.1.01.016',
  'desc_cuenta': 'Infraestructura de Campamentos Capitalizado'},
 {'row': 44,
  'categoria': 'CAMPAMENTO',
  'producto': 'Infraestructura servicios',
  'cuenta': '1.2.1.01.016',
  'desc_cuenta': 'Infraestructura de Campamentos Capitalizado'},
 {'row': 45,
  'categoria': 'CAMPAMENTO',
  'producto': 'EPP',
  'cuenta': '1.2.1.01.017',
  'desc_cuenta': 'Accesorios de Seguridad Capitalizado'},
 {'row': 46,
  'categoria': 'CAMPAMENTO',
  'producto': 'Ropa de trabajo',
  'cuenta': '1.2.1.01.017',
  'desc_cuenta': 'Accesorios de Seguridad Capitalizado'},
 {'row': 47,
  'categoria': 'CAMPAMENTO',
  'producto': 'Servicio higiene y seguridad',
  'cuenta': '1.2.1.01.017',
  'desc_cuenta': 'Accesorios de Seguridad Capitalizado'},
 {'row': 48,
  'categoria': 'CAMPAMENTO',
  'producto': 'Alquiler deposito capitalizado',
  'cuenta': '1.2.1.01.020',
  'desc_cuenta': 'Alquiler de Inmueble Capitalizado'},
 {'row': 49,
  'categoria': 'CAMPAMENTO',
  'producto': 'Medioambiente IIA',
  'cuenta': '1.2.1.01.021',
  'desc_cuenta': 'Impacto Ambiental Capitalizado'},
 {'row': 50,
  'categoria': 'CAMPAMENTO',
  'producto': 'Honorarios',
  'cuenta': '1.2.1.01.021',
  'desc_cuenta': 'Impacto Ambiental Capitalizado'},
 {'row': 51,
  'categoria': 'CAMPAMENTO',
  'producto': 'Permisos',
  'cuenta': '1.2.1.01.021',
  'desc_cuenta': 'Impacto Ambiental Capitalizado'},
 {'row': 52,
  'categoria': 'CAMPAMENTO',
  'producto': 'Sueldos capitalizados',
  'cuenta': '1.2.1.01.024',
  'desc_cuenta': 'Sueldos Capitalizados'},
 {'row': 53,
  'categoria': 'BIENES DE USO',
  'producto': 'B. Uso Rodados',
  'cuenta': '1.2.3.02.001',
  'desc_cuenta': 'Valor de Origen Rodados'},
 {'row': 54,
  'categoria': 'BIENES DE USO',
  'producto': 'B. Uso Maquinas',
  'cuenta': '1.2.3.03.001',
  'desc_cuenta': 'Valor de Origen Maquinarias y Equipos'},
 {'row': 55,
  'categoria': 'BIENES DE USO',
  'producto': 'B. Uso Muebles',
  'cuenta': '1.2.3.05.001',
  'desc_cuenta': 'Valor de Origen Muebles y Utiles'},
 {'row': 56,
  'categoria': 'BIENES DE USO',
  'producto': 'B. Uso Telefono',
  'cuenta': '1.2.3.06.001',
  'desc_cuenta': 'Valor de Origen Equipos de Computacion'},
 {'row': 57,
  'categoria': 'BIENES DE USO',
  'producto': 'B. Uso Notebook',
  'cuenta': '1.2.3.06.001',
  'desc_cuenta': 'Valor de Origen Equipos de Computacion'},
 {'row': 58,
  'categoria': 'BIENES DE USO',
  'producto': 'B. Uso Tablet',
  'cuenta': '1.2.3.06.001',
  'desc_cuenta': 'Valor de Origen Equipos de Computacion'},
 {'row': 59,
  'categoria': 'BIENES DE USO',
  'producto': 'B. Uso Impresora',
  'cuenta': '1.2.3.06.001',
  'desc_cuenta': 'Valor de Origen Equipos de Computacion'},
 {'row': 60,
  'categoria': 'BIENES DE USO',
  'producto': 'B. Uso Monitor',
  'cuenta': '1.2.3.06.001',
  'desc_cuenta': 'Valor de Origen Equipos de Computacion'},
 {'row': 61,
  'categoria': 'TARJETAS',
  'producto': 'TC ICBC a pagar',
  'cuenta': '2.1.2.01.004',
  'desc_cuenta': 'TC ICBC a pagar'},
 {'row': 62,
  'categoria': 'TARJETAS',
  'producto': 'TC MACRO a pagar',
  'cuenta': '2.1.2.01.005',
  'desc_cuenta': 'TC MACRO a pagar'},
 {'row': 63,
  'categoria': 'ALQUILERES',
  'producto': 'Alquiler Oficina',
  'cuenta': '5.1.1.01.001',
  'desc_cuenta': 'Alquiler de oficina'},
 {'row': 64,
  'categoria': 'ALQUILERES',
  'producto': 'Alquiler Otros',
  'cuenta': '5.1.1.01.002',
  'desc_cuenta': 'Alquiler - Varios'},
 {'row': 65,
  'categoria': 'ALQUILERES',
  'producto': 'Alquiler Vehiculo',
  'cuenta': '5.1.1.01.003',
  'desc_cuenta': 'Alquiler de Rodados'},
 {'row': 66,
  'categoria': 'BANCARIOS Y FINANCIEROS',
  'producto': 'Gastos Bancarios',
  'cuenta': '5.3.1.01.001',
  'desc_cuenta': 'Gastos Bancarios'},
 {'row': 67,
  'categoria': 'BANCARIOS Y FINANCIEROS',
  'producto': 'Intereses Bancarios',
  'cuenta': '5.3.1.01.002',
  'desc_cuenta': 'Intereses Bancarios'},
 {'row': 68,
  'categoria': 'BANCARIOS Y FINANCIEROS',
  'producto': 'Comisiones Tarjetas de Crédito',
  'cuenta': '5.3.1.01.003',
  'desc_cuenta': 'Comisiones Tarjetas de Crédito'},
 {'row': 69,
  'categoria': 'BANCARIOS Y FINANCIEROS',
  'producto': 'Comisiones Bancarios',
  'cuenta': '5.3.1.01.004',
  'desc_cuenta': 'Comisiones Bancarios'},
 {'row': 70,
  'categoria': 'BANCARIOS Y FINANCIEROS',
  'producto': 'Servicios Interbancarios',
  'cuenta': '5.3.1.01.005',
  'desc_cuenta': 'Servicios Interbancarios'},
 {'row': 71,
  'categoria': 'BANCARIOS Y FINANCIEROS',
  'producto': 'Intereses Proveedores',
  'cuenta': '5.3.2.01.001',
  'desc_cuenta': 'Intereses Proveedores'},
 {'row': 72,
  'categoria': 'GASTOS DE OFICINA',
  'producto': 'Articulos de Limpieza',
  'cuenta': '5.1.3.01.006',
  'desc_cuenta': 'Articulos de Limpieza'},
 {'row': 73,
  'categoria': 'GASTOS DE OFICINA',
  'producto': 'Viveres Oficina',
  'cuenta': '5.5.3.01.007',
  'desc_cuenta': 'Almuerzos vs del personal'},
 {'row': 74,
  'categoria': 'GASTOS DE OFICINA',
  'producto': 'Comidas Oficina',
  'cuenta': '5.5.3.01.007',
  'desc_cuenta': 'Almuerzos vs del personal'},
 {'row': 75,
  'categoria': 'GASTOS DE OFICINA',
  'producto': 'Varios Oficina',
  'cuenta': '5.5.3.01.011',
  'desc_cuenta': 'Deudores Incobrables'},
 {'row': 76,
  'categoria': 'HONORARIOS',
  'producto': 'Honorarios Contables',
  'cuenta': '5.2.2.01.001',
  'desc_cuenta': 'Honorarios de Contabilidad'},
 {'row': 77,
  'categoria': 'HONORARIOS',
  'producto': 'Honorarios Legales',
  'cuenta': '5.2.2.01.002',
  'desc_cuenta': 'Honorarios Legales'},
 {'row': 78,
  'categoria': 'HONORARIOS',
  'producto': 'Honorarios Escribano',
  'cuenta': '5.2.2.01.003',
  'desc_cuenta': 'Escribania'},
 {'row': 79,
  'categoria': 'HONORARIOS',
  'producto': 'Honorarios Director',
  'cuenta': '5.2.2.01.004',
  'desc_cuenta': 'Honorarios de Director'},
 {'row': 80,
  'categoria': 'HONORARIOS',
  'producto': 'Honorarios Consultor',
  'cuenta': '5.2.2.01.006',
  'desc_cuenta': 'Honorarios de Consultoria'},
 {'row': 81,
  'categoria': 'IMPUESTOS Y CONTRIBUCIONES',
  'producto': 'Multas e Intereses Impositivos',
  'cuenta': '5.3.2.01.002',
  'desc_cuenta': 'Multas e Intereses Impositivos'},
 {'row': 82,
  'categoria': 'IMPUESTOS Y CONTRIBUCIONES',
  'producto': 'Autonomos',
  'cuenta': '5.5.3.01.008',
  'desc_cuenta': 'Autonomos del personal'},
 {'row': 83,
  'categoria': 'INSTITUCIONALES',
  'producto': 'Publicidad y Propaganda',
  'cuenta': '5.4.1.01.001',
  'desc_cuenta': 'Publicidad y Propaganda'},
 {'row': 84,
  'categoria': 'INSTITUCIONALES',
  'producto': 'Regalos Corporativos',
  'cuenta': '5.5.3.01.006',
  'desc_cuenta': 'Otros gastos de rrhh'},
 {'row': 85,
  'categoria': 'INSTITUCIONALES',
  'producto': 'Donaciones',
  'cuenta': '5.5.3.01.014',
  'desc_cuenta': 'Donaciones'},
 {'row': 86,
  'categoria': 'INSTITUCIONALES',
  'producto': 'Cuotas por Membresías',
  'cuenta': '5.5.3.01.015',
  'desc_cuenta': 'Memberships/Prof. Dues'},
 {'row': 87,
  'categoria': 'INSTITUCIONALES',
  'producto': 'Otros gastos Membresías',
  'cuenta': '5.5.3.01.015',
  'desc_cuenta': 'Memberships/Prof. Dues'},
 {'row': 88,
  'categoria': 'MANTENIMIENTO',
  'producto': 'Alarma Mantenimiento',
  'cuenta': '5.1.2.01.003',
  'desc_cuenta': 'Servicios de Seguridad'},
 {'row': 89,
  'categoria': 'MANTENIMIENTO',
  'producto': 'Reparacion de Maquinaria',
  'cuenta': '5.1.3.01.001',
  'desc_cuenta': 'Reparación de Maquinarias'},
 {'row': 90,
  'categoria': 'MANTENIMIENTO',
  'producto': 'Reparacion y mantenimiento de oficina',
  'cuenta': '5.1.3.01.002',
  'desc_cuenta': 'Reparacion y mantenimiento de oficina'},
 {'row': 91,
  'categoria': 'MANTENIMIENTO',
  'producto': 'Repuestos',
  'cuenta': '5.1.3.01.003',
  'desc_cuenta': 'Repuestos'},
 {'row': 92,
  'categoria': 'MANTENIMIENTO',
  'producto': 'Reparación Equipos de Computación',
  'cuenta': '5.1.3.01.004',
  'desc_cuenta': 'Reparación Equipos de Computación'},
 {'row': 93,
  'categoria': 'MANTENIMIENTO',
  'producto': 'Insumos para Mantenimiento',
  'cuenta': '5.1.3.01.005',
  'desc_cuenta': 'Insumos para Mantenimiento'},
 {'row': 94,
  'categoria': 'MOVILIDAD Y VIAJES',
  'producto': 'Fletes oficina',
  'cuenta': '5.1.4.01.001',
  'desc_cuenta': 'Fletes'},
 {'row': 95,
  'categoria': 'MOVILIDAD Y VIAJES',
  'producto': 'Alojamientos oficina',
  'cuenta': '5.1.4.01.002',
  'desc_cuenta': 'Alojamiento'},
 {'row': 96,
  'categoria': 'MOVILIDAD Y VIAJES',
  'producto': 'Remis Taxi',
  'cuenta': '5.5.3.01.003',
  'desc_cuenta': 'Gastos de Traslado'},
 {'row': 97,
  'categoria': 'MOVILIDAD Y VIAJES',
  'producto': 'Combustible Oficina',
  'cuenta': '5.5.3.01.013',
  'desc_cuenta': 'Combustibles'},
 {'row': 98, 'categoria': 'PERSONAL', 'producto': 'Sueldos', 'cuenta': '5.2.1.01.001', 'desc_cuenta': 'Sueldos'},
 {'row': 99,
  'categoria': 'PERSONAL',
  'producto': 'Capacitacion',
  'cuenta': '5.5.3.01.001',
  'desc_cuenta': 'Capacitación'},
 {'row': 100,
  'categoria': 'PERSONAL',
  'producto': 'Preocupacionales',
  'cuenta': '5.5.3.01.002',
  'desc_cuenta': 'Gastos Médicos'},
 {'row': 101,
  'categoria': 'PERSONAL',
  'producto': 'Ropa de Trabajo Oficina',
  'cuenta': '5.5.3.01.005',
  'desc_cuenta': 'Ropa de trabajo'},
 {'row': 102,
  'categoria': 'SEGUROS',
  'producto': 'Seguros Accidentes de Trabajo',
  'cuenta': '5.2.3.01.005',
  'desc_cuenta': 'Seguro de Accidente de Trabajo'},
 {'row': 103,
  'categoria': 'SEGUROS',
  'producto': 'Otros Seguros',
  'cuenta': '5.2.3.01.006',
  'desc_cuenta': 'Otros Seguros'},
 {'row': 104, 'categoria': 'SERVICIOS', 'producto': 'Luz', 'cuenta': '5.1.2.01.001', 'desc_cuenta': 'Electricidad'},
 {'row': 105,
  'categoria': 'SERVICIOS',
  'producto': 'Alarma Servicio',
  'cuenta': '5.1.2.01.003',
  'desc_cuenta': 'Servicios de Seguridad'},
 {'row': 106, 'categoria': 'SERVICIOS', 'producto': 'Agua', 'cuenta': '5.1.2.01.004', 'desc_cuenta': 'Agua'},
 {'row': 107, 'categoria': 'SERVICIOS', 'producto': 'Internet', 'cuenta': '5.1.2.01.005', 'desc_cuenta': 'Internet'},
 {'row': 108, 'categoria': 'SERVICIOS', 'producto': 'Telefono', 'cuenta': '5.1.2.01.006', 'desc_cuenta': 'Telefonia'}]
__EOF_AUDIT__
cat > ~/tmp/al9_productos/scripts/01_cargar_productos_aldebaran.py <<'__EOF_AUDIT__'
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
__EOF_AUDIT__
chmod +x ~/tmp/al9_productos/run_all.sh 2>/dev/null
echo 'Instalado en ~/tmp/al9_productos:'; ls -R ~/tmp/al9_productos | head -50

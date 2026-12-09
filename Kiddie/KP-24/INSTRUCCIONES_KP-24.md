# KP-24: Lista de Precios por Unidad, por Bulto y por Volumen

**Proyecto:** Kiddie Papelera / Kiddie Distribuciones  
**Entorno:** Odoo.sh (Odoo 19.0+e Enterprise)  
**Modo por defecto:** `DRY_RUN=1` (Simulación segura con `ROLLBACK`)

---

## 1. Arquitectura de la Solución

En el Punto de Venta (PoS) estándar de Odoo 19 se utiliza una única lista de precios por ticket/transacción. Para unificar la operatoria comercial sin perder los márgenes diferenciados de desglose ni romper las referencias históricas en contactos, cotizaciones y sesiones de PdV:

```mermaid
flowchart LR
    subgraph Antes["Estructura Anterior"]
        P["Público (ARS) - ID 1"]
        M["Mayorista (ARS) - ID 2"]
        D["Desglose - Venta por Unidad (ARS)"]
    end

    subgraph Despues["Nueva Estructura KP-24"]
        U["1. Por Unidad (ARS) - ID 1"]
        B["2. Por Bulto (ARS) - ID 2"]
        V["3. Por Volumen (ARS) - Nueva"]
        DA["Desglose (Archivada active=False)"]
    end

    D -->|"969 prod. CON desglose"| U
    P -->|"Resto prod. SIN desglose"| U
    P -->|"969 prod. CON desglose"| B
    M -->|"Resto prod. SIN desglose"| B
    M -->|"100% catálogo (base futura)"| V
    D -.->|"Conserva historial"| DA
```

### Matriz de Reglas por Tipo de Producto

| Lista Resultante | Secuencia | Productos **CON Desglose** (969 ítems, ej. Cartulina Chambril `[2675]`) | Productos **SIN Desglose** (resto catálogo, ej. Bolígrafo) |
| :--- | :---: | :--- | :--- |
| **`Por Unidad (ARS)`** *(ex Público)* | `1` | Margen **ex Desglose** (`+90%` en `[2675]`) | Margen **ex Público** (`+70%`) |
| **`Por Bulto (ARS)`** *(ex Mayorista)* | `2` | Margen **ex Público** (`+40%` en `[2675]`) | Margen **ex Mayorista** (`+35%`) |
| **`Por Volumen (ARS)`** *(Nueva)* | `3` | Margen **ex Mayorista** (`+35%` en `[2675]`) | Margen **ex Mayorista** (`+35%`) |
| **`30 Días (ARS)`** | `4` | Sin cambios | Sin cambios |
| **`Licitación (ARS)`** | `5` | Sin cambios | Sin cambios |
| **`Lista 5 (ARS)`** | `6` | Sin cambios | Sin cambios |
| **`Lista 6 (ARS)`** | `7` | Sin cambios | Sin cambios |
| **`Desglose - Venta por Unidad (ARS)`** | — | **Archivada (`active=False`)** conservando reglas e historial | — |

---

## 2. Contenido de la Suite `KP-24`

| Archivo | Función | Escritura |
| :--- | :--- | :--- |
| `instalar_en_sh.sh` | Instalador autocontenido en un solo pegado hacia `~/tmp/KP-24` | Crea archivos en `~/tmp/KP-24` |
| `run_all.sh` | Ejecuta todos los scripts en `odoo-bin shell` y empaqueta un `.zip` de evidencia | Respeta `DRY_RUN` (`1` por defecto) |
| `scripts/_lib.py` | Helpers multi-idioma (`es_AR`/`en_US`), payload KP-13 y control de memoria RAM | Helpers |
| `scripts/01_diagnostico_listas_actuales.py` | Releva listas, clientes, `pos.config`, estado de costos KP-13 y proyección | **100% Solo Lectura** |
| `scripts/02_reestructurar_listas_precios.py` | Crea `Por Volumen (ARS)` y transforma `Por Unidad (ARS)` y `Por Bulto (ARS)` (idempotente) | `DRY_RUN=1` / `DRY_RUN=0` |
| `scripts/03_configurar_pos_y_archivar_desglose.py` | Reasigna contactos si apuntaban a Desglose, habilita las 3 listas en `pos.config` y archiva `Desglose` | `DRY_RUN=1` / `DRY_RUN=0` |
| `scripts/04_simulacion_y_verificacion_kp24.py` | Valida precios reales con `_get_product_price` en productos testigo (CON y SIN desglose) | **100% Solo Lectura** |

---

## 3. Paso a Paso en Odoo.sh (Staging -> Producción)

> [!IMPORTANT]
> Antes de correr el paso persistente (`DRY_RUN=0`), verificar que las cajas del **Punto de Venta** estén cerradas si se desea que el script `03` actualice automáticamente `pos.config` en la misma pasada (si hubiera una sesión abierta, el script `03` usa `savepoint()`, no rompe nada e informa qué sesión cerrar para re-ejecutarlo).

### Paso 1: Relevar entorno en la terminal de Odoo.sh (Staging primero)
```bash
whoami; hostname; echo "PGDATABASE=$PGDATABASE"
odoo-bin --version
```

### Paso 2: Instalar los scripts en `~/tmp/KP-24`
Abrir localmente `instalar_en_sh.sh`, copiar **todo** su contenido y pegarlo en el Shell de Odoo.sh. Luego verificar integridad y permisos:
```bash
cd ~/tmp/KP-24 && sed -i 's/\r$//' run_all.sh scripts/*.py && chmod +x run_all.sh && md5sum run_all.sh scripts/*.py
```

**MD5 esperados:**
```text
3dc10857b129c414b5a542ca0ccf9d62  run_all.sh
995e0052bee0071f144cd5afb5857af5  scripts/_lib.py
31ccf84a2b2179fb348ad05adc9b72a8  scripts/01_diagnostico_listas_actuales.py
afe8bad9f09b9c1a29209bd2028d4082  scripts/02_reestructurar_listas_precios.py
8cfbdb5cb8a50aa997602f24a7358a0b  scripts/03_configurar_pos_y_archivar_desglose.py
e42209cd2cfaaff79a29c764013e9483  scripts/04_simulacion_y_verificacion_kp24.py
```

### Paso 3: Ejecutar en modo SIMULACIÓN (`DRY_RUN=1`)
```bash
cd ~/tmp/KP-24 && DRY_RUN=1 bash run_all.sh
```
Verificar que no existan errores ni alertas críticas:
```bash
grep -l "Traceback\|!! ERROR\|\[ERROR CRÍTICO\]" ~/tmp/KP-24/resultados_dryrun_*/*.txt || echo "Simulación limpia sin errores"
```
Podés inspeccionar el resumen de verificación directamente en consola:
```bash
tail -n 45 ~/tmp/KP-24/resultados_dryrun_*/04_simulacion_y_verificacion_kp24.txt
```

### Paso 4: Ejecutar en modo PERSISTENTE (`DRY_RUN=0`)
Una vez validada la simulación en **Staging** (y posteriormente en **Producción**, confirmando que el prompt muestre `[production/19.0]`):
```bash
cd ~/tmp/KP-24 && DRY_RUN=0 bash run_all.sh
```

### Paso 5: Descargar respaldo de auditoría
Desde la pestaña **Editor** de Odoo.sh, navegar a `tmp/KP-24/` y descargar el archivo `KP-24_commit_AAAAMMDD_HHMMSS.zip`.

---

## 4. Checklist de Validación Funcional (Smoke Test en UI)

- [ ] **Ventas > Productos > Tarifas (Listas de precios):**
  - Verificar orden y nombres: `1. Por Unidad (ARS)`, `2. Por Bulto (ARS)`, `3. Por Volumen (ARS)`, `4. 30 Días (ARS)`, `5. Licitación (ARS)`, `6. Lista 5 (ARS)`, `7. Lista 6 (ARS)`.
  - Filtrar por *Archivado* y confirmar que `Desglose - Venta por Unidad (ARS)` figura inactiva con sus reglas preservadas.
- [ ] **Cotización de prueba en Ventas:**
  - Producto CON desglose `[2675] CARTULINA CHAMBRIL 74 X 110 - 150 GR - 125 HJ.`:
    - `1 Unidades` con lista `Por Unidad (ARS)` -> aplica margen de desglose (`+90%`).
    - `1 Bulto x 125` con lista `Por Bulto (ARS)` -> aplica margen de bulto ex Público (`+40%`).
    - `1 Bulto x 125` con lista `Por Volumen (ARS)` -> aplica margen ex Mayorista (`+35%`).
  - Producto SIN desglose (ej. Bolígrafo / `[1051]`):
    - `Por Unidad (ARS)` mantiene margen ex Público; `Por Bulto (ARS)` y `Por Volumen (ARS)` aplican margen ex Mayorista.
- [ ] **Punto de Venta > Configuración > Ajustes:**
  - Confirmar que el PdV tiene **Por Unidad (ARS)** como lista por defecto y disponibles **Por Unidad (ARS)**, **Por Bulto (ARS)** y **Por Volumen (ARS)**.
  - Abrir sesión de PdV y agregar en un mismo ticket 1 hoja de Cartulina Chambril + 1 Bolígrafo con `Por Unidad (ARS)`: ambos toman su precio minorista unitario correcto sin cambiar de lista.

---

## 5. Limpieza Opcional
Una vez descargado el `.zip` de respaldo y validado en producción:
```bash
rm -rf ~/tmp/KP-24
```

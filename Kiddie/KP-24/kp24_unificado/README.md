# KP-24 Unificado — Carga de Productos, Costos (ARS / USD=0), Lista USD y Listas ARS con Márgenes

**Cliente:** Kiddie Distribuciones (Odoo 19.0+e Enterprise — Odoo.sh)  
**Fuente de datos:** `Sistema Cristian 27-10.xlsx` empaquetado en `data/excel_snapshot.json.gz` (6.944 productos: **5.974 ARS**, **970 USD**, **966 con desglose**, **72 con `margen6 > 0`**, **123 proveedores**).

---

## 1. Arquitectura de Precios Final

```mermaid
flowchart LR
    subgraph Productos["Maestro de Productos (product.template)"]
        PA["5.974 Productos ARS\nstandard_price = costo_unit_ars"]
        PU["970 Productos USD\nstandard_price = 0.0"]
    end

    subgraph USD["Lista de Precios en Dólares (USD) - Seq 10"]
        LU["970 reglas FIJAS (costo neto unitario USD)\nSIN regla global | SIN productos ARS\nFuera de PdV y Website"]
    end

    subgraph ARS["7 Listas Unificadas en ARS (Convención KP-24)"]
        L1["1. Por Unidad (ARS)\ndesglose=1: m7 | desglose=0: m1"]
        L2["2. Por Bulto (ARS)\ndesglose=1: m1 | desglose=0: m2"]
        L3["3. Por Volumen (ARS)\ntodos: m2"]
        L4["4. 30 Días (ARS) - m3"]
        L5["5. Licitación (ARS) - m4"]
        L6["6. Lista 5 (ARS) - m5"]
        L7["7. Lista 6 (ARS) - m6 (>0)"]
    end

    PA -->|"base = standard_price\nprice_discount = -margen%"| ARS
    PU -.->|"sin costo en ficha"| LU
    LU -->|"base = pricelist (USD->ARS TC hoy)\nprice_discount = -margen%"| ARS
```

### Matriz de Márgenes KP-24 desde el Excel

| Lista Resultante | Seq | `desglose = 1` (966) | `desglose = 0` (5.978) | Base ARS | Base USD |
| :--- | :---: | :--- | :--- | :--- | :--- |
| **`Por Unidad (ARS)`** *(ex Público)* | `1` | `margen7` *(fallback `m1` si `<=0`)* | `margenmin1` | `standard_price` | `Lista USD` |
| **`Por Bulto (ARS)`** *(ex Mayorista)* | `2` | `margenmin1` | `margenmin2` | `standard_price` | `Lista USD` |
| **`Por Volumen (ARS)`** | `3` | `margenmin2` | `margenmin2` | `standard_price` | `Lista USD` |
| **`30 Días (ARS)`** | `4` | `margenmin3` | `margenmin3` | `standard_price` | `Lista USD` |
| **`Licitación (ARS)`** | `5` | `margenmay` | `margenmay` | `standard_price` | `Lista USD` |
| **`Lista 5 (ARS)`** | `6` | `margendis` | `margendis` | `standard_price` | `Lista USD` |
| **`Lista 6 (ARS)`** | `7` | — | `margen6` *(solo `>0`, 72 ítems)* | `standard_price` | `Lista USD` |
| **`Lista de Precios en Dólares (USD)`** | `10` | `costo_bulto_usd / uni_bulto` *(113)* | `costo_bulto_usd` *(857)* | *Excluidos* | Regla fija |
| **`Desglose - Venta por Unidad (ARS)`** | — | **Archivada (`active=False`)** | — | — | — |

> **Nota sobre `standard_price = 0` en USD:** los 970 productos USD quedan con costo `0.0` en la ficha de producto según lo acordado. Tené en cuenta que en reportes estándar de **Margen en Ventas** o **valuación de inventario FIFO/AVCO**, esos productos mostrarán costo 0 hasta que ingresen compras reales en USD o se consulte la Lista USD.

---

## 2. Scripts incluidos

| Archivo | Función | Modo |
| :--- | :--- | :--- |
| `scripts/_lib.py` | Helpers Odoo 17/18/19, carga del snapshot Excel, resolución de listas sin colisiones | Helpers |
| `scripts/01_diagnostico_prod.py` | Relevamiento total: monedas/TC, `decimal.precision`, prueba SQL/ORM de USD chico, listas, `base.automation`, `pos.config`, código instalado (`multi_pricelist`), diff Excel vs Odoo | **100% Solo lectura** |
| `scripts/02_cargar_productos_nuevos.py` | Crea únicamente productos faltantes (no duplica archivados ni barcodes repetidos) | `DRY_RUN` |
| `scripts/03_costos_y_lista_usd.py` | `standard_price` (ARS=Excel, USD=0), limpia Lista USD (sin global ni ARS), carga 970 costos USD fijos y desactiva automatizaciones legacy de `lista_ars_combinada` | `DRY_RUN` |
| `scripts/04_listas_ars_unificadas_kp24.py` | Reestructura y sincroniza las 7 listas ARS con fórmula directa desde Excel (ARS=`standard_price`, USD=`base_pricelist=Lista USD`) | `DRY_RUN` |
| `scripts/05_pos_contactos_y_archivar_desglose.py` | Reasigna contactos de `Desglose`, configura `pos.config` (sin `Desglose` ni `Lista USD`), archiva `Desglose` | `DRY_RUN` |
| `scripts/06_verificacion_integral.py` | Barrido completo de los 6.944 productos + testigos ARS/USD/Desglose + prueba `sale.order.line` en savepoint | **100% Solo lectura** |

---

## 3. Paso a Paso en Odoo.sh (Producción `[production/19.0]`)

1. **Subir el paquete:** en la pestaña **Editor** de Odoo.sh, crear/abrir `tmp/` y subir `kp24_unificado_upload.zip` (clic derecho -> Upload). Luego en el **Shell**:
   ```bash
   mkdir -p ~/tmp && cd ~/tmp && unzip -o kp24_unificado_upload.zip
   cd ~/tmp/kp24_unificado && sed -i 's/\r$//' run_all.sh scripts/*.py && chmod +x run_all.sh
   ```
   *(Verificar que el prompt diga `[production/19.0]` y que `echo "PGDATABASE=$PGDATABASE"` sea la base esperada.)*

2. **Paso 1 — Diagnóstico solo lectura (`MODE=diag`):**
   ```bash
   cd ~/tmp/kp24_unificado && MODE=diag bash run_all.sh
   ```
   Descargar `tmp/kp24_unificado/kp24_unificado_diag_*.zip` desde el Editor y revisar **antes de escribir**:
   - `decimal.precision('Product Price')` y la prueba SQL/ORM de `0.005273` (`[13510]`) y `0.182819` (`[2675]`).
   - Qué listas existen (`ID 4` vs `ID 31`, `ID 38`/`32`, `ID 40`).
   - Cotización USD vigente del día y si hay crons activos.
   - Si hay stock en categorías `real_time`.
   - Cuántos productos nuevos se crearán y qué automatizaciones legacy existen.

3. **Paso 2 — Simulación completa end-to-end (`DRY_RUN=1`, rollback final garantizado):**
   ```bash
   cd ~/tmp/kp24_unificado && DRY_RUN=1 bash run_all.sh
   ```
   Revisar `02_06_simulacion_end_to_end.txt` y confirmar `0` errores estructurales y precios exactos.

4. **Paso 3 — Aplicación real en Producción (`DRY_RUN=0`, COMMIT):**
   > Hacer un **backup manual** en Odoo.sh antes de correr este paso y verificar que las cajas del PdV estén cerradas.
   ```bash
   cd ~/tmp/kp24_unificado && DRY_RUN=0 bash run_all.sh
   ```

5. **Limpieza opcional** (una vez descargados los `.zip` de evidencia):
   ```bash
   rm -rf ~/tmp/kp24_unificado ~/tmp/kp24_unificado_upload.zip
   ```

---

## 4. Variables opcionales de control

- `PL_USD_ID=4` / `PL_ARS_UNIDAD_ID=1`: forzar IDs exactos si hubiera listas duplicadas.
- `CREATE_MISSING_CATEGS=0`: no crear categorías faltantes (usar `All`).
- `CREATE_MISSING_SUPPLIERS=0`: no crear proveedores faltantes (por defecto `1`: crea `CASCASI DOMINGO`, `LAMA`, `REXON TRADE SA`, `PDF GRUP` con datos del Excel y `l10n_ar`).
- `SKIP_CODES=none`: desactiva la exclusión por defecto (`38779` prueba `QWD` y `38780..38787` Húsares `6228..6236` duplicados), o pasar códigos extra separados por coma.
- `CREATE_BULTO_UOM=0`: no crear UdMs `Bulto x N` en productos nuevos.
- `REACTIVATE_ARCHIVED=1`: reactivar productos archivados que reaparecen en el Excel.
- `INCLUDE_ZERO_COST=1`: poner `standard_price = 0` también en los 11 productos ARS con `costoreal <= 0`.
- `ALLOW_STOCK_REVAL=1`: permitir cambiar `standard_price` aun si hay stock en categorías `real_time`.

# Traspaso: FA-B 00002-00003053 Odoo vs ARCA (Jump NB SRL / Dubidaba)

Fecha de este resumen: 15/12/2026.
Cliente: JUMP NB SRL (Dubidaba), CUIT 30-71887072-7. Odoo 18 Enterprise en Odoo.sh, con la localización argentina de ADHOC.
Ventas de entradas por eCommerce, facturadas en el punto de venta 2 (Factura B).

---

## 1. La consulta del cliente

El estudio contable bajó el listado de comprobantes de ARCA y encontró que la **FA-B 00002-00003053** no coincidía con Odoo:

| | Odoo (antes de la corrección) | ARCA |
|---|---|---|
| Cliente | María Belén Selis | Mariana Inés Pérez Osán (CUIT 23-34068063-4) |
| Fecha | 15/11/2026 | 14/11/2026 |
| Total | $18.000 | $90.000,01 (neto 74.380,17 + IVA 15.619,84) |
| CAE | **vacío** | 86462718707856 |
| Pedido | S01849 | — |

---

## 2. Qué pasó (causa raíz, confirmada con los logs de Odoo.sh)

### 14/11 16:37: ARCA emite un duplicado de Pérez Osán
- Mariana Pérez Osán paga en la web. Su navegador consulta **dos veces a la vez** el estado del pago, y cada consulta publica la factura y pide CAE.
- La primera obtiene la **3052** en ARCA y queda guardada en Odoo.
- La segunda pide la **3053**, que ARCA autoriza. Pero en Odoo choca con la primera (`could not serialize access due to concurrent update`) y se deshace.
- Resultado: **ARCA tiene la 3053 (duplicado de Pérez Osán) y Odoo no.**

### 14/11 al 15/11: 19 horas de rechazos
- Odoo **no le pregunta a ARCA qué número sigue**: numera con su propia secuencia (última publicada + 1). Como para Odoo la última era la 3052, toda factura web nueva tomaba la 3053.
- ARCA rechazaba cada una con el **error 10016** (número ya usado). El proceso automático de post-proceso de pagos reintentaba cada 10 minutos. Solo para la venta de Selis hubo más de 100 rechazos.
- Ningún rechazo deja comprobante en ARCA.

### 15/11 12:46: la factura de Selis queda publicada sin CAE
- En medio de un reintento vence el token de ARCA, que dura 12 h. Odoo lo renueva y, al renovarlo, **guarda todo lo que estaba en curso**: el pedido confirmado y la factura de Selis publicada como 3053.
- Después, el pedido de CAE falla dentro de la propia localización (`'NoneType' object has no attribute 'CbteFch'`). Se deshace solo lo posterior al guardado.
- Resultado: la factura queda **publicada como 3053, sin CAE y sin XML enviado ni recibido**. Como ya figura publicada, el proceso la da por terminada y sigue: la siguiente venta toma el 3054, que ARCA acepta.
- El 15/11 a las 21:18 se le envía por mail a Selis el PDF sin CAE. **No tiene validez fiscal.**

### Por qué nadie se enteró
- **Odoo no tiene un control** que impida dejar publicada una factura electrónica sin CAE.
- **Los errores quedaron solo en el log** del proceso automático, sin ningún aviso al usuario.

**La factura de Selis nunca llegó a ARCA como comprobante válido**: se verificó consultando ARCA directamente, y la 3053 en ARCA es solo la de Pérez Osán.

*Pendiente técnico menor:* identificar la línea exacta del guardado intermedio al renovar el token. No cambia el diagnóstico.

---

## 3. Alcance: no es un caso aislado

Se comparó todo el punto de venta 2 contra ARCA, número por número. Hay **9 números con el mismo tipo de problema** desde abril de 2026. Se agrupan en tres casos.

### Grupo A: ARCA y Odoo son la misma factura, pero a Odoo le faltaba el CAE
No requiere acción fiscal: alcanza con cargar en Odoo el CAE y la fecha de ARCA.

| Nro | Cliente | Total | Fecha ARCA | CAE ARCA | Situación en Odoo |
|---|---|---|---|---|---|
| 99 | Achabal Florencia | $107.000 | 22/04 | 86162635603718 | Estaba en borrador, con CAE |
| 732 | Alvaro Liverato | $18.000 | 22/05 (Odoo decía 23/05) | 86216618668527 | Publicada sin CAE |
| 912 | Emilia Agüero Pistán | $24.000 | 30/05 (Odoo decía 31/05) | 86227627028743 | Publicada sin CAE |

### Grupo B: duplicados en ARCA de ventas que ya tienen su factura válida
**Este grupo requiere nota de crédito.** ARCA emitió dos veces la misma venta, así que el duplicado se anula con NC. Además, el número lo ocupaba en Odoo otro cliente, sin CAE, que necesita una factura nueva.

| Nro | Duplicado en ARCA | Total | Fecha ARCA | Factura válida de esa venta | Ocupaba el número en Odoo (sin CAE) |
|---|---|---|---|---|---|
| 349 | Sofía (DNI 34721033) | $180.000 | 02/05 | FB 348 | Lorena Rodríguez Dagum, $36.000 |
| 356 | Marcelo Casimiro (DNI 30508555) | $48.000,01 | 02/05 | FB 366 | Diego Cieri, $168.000 |
| 3053 | Mariana Pérez Osán (CUIT 23340680634) | $90.000,01 | 14/11 | FB 3052 | María Belén Selis, $18.000 |

### Grupo C: el comprobante de ARCA es la única factura de esa venta
No es duplicado y **no lleva NC**. En Odoo, la factura real había quedado en borrador y el número lo ocupaba otro cliente sin CAE, que necesita una factura nueva.

| Nro | Factura real en ARCA | Total | Fecha ARCA | Ocupaba el número en Odoo (sin CAE) |
|---|---|---|---|---|
| 915 | Darío Alfredo Nieva (DNI 35482357) | $24.000 | 31/05 | Rocío, $42.000 |
| 1091 | Sebastián (DNI 27550111) | $120.000,01 | 12/06 | Laila Elizabet Yarade, $18.000 |
| 2972 | Lety (DNI 33250403) | $18.000 | 21/08 | Laura Araceli del Cont, $18.000 |

### Resumen
- **3 NC B**, para los duplicados del grupo B: Sofía, Casimiro y Pérez Osán.
- **6 facturas nuevas con CAE**, para quienes tenían una factura sin CAE: Lorena, Cieri, Selis, Rocío, Laila y Laura.
- **6 registros que solo había que corregir en Odoo** (grupos A y C), sin acción fiscal.

---

## 4. ¿Fue una resecuenciación?

**No exactamente.** No se renumeró la secuencia: **se alineó Odoo con lo que ya existe en ARCA**, número por número, y cada asignación se validó contra ARCA en vivo (receptor, neto, total y CAE). Además:

- No se emitió nada en ARCA.
- Ningún número cambió en ARCA.
- La secuencia de Odoo sigue continua: la última es 3087, igual que en ARCA.

Lo que **sí** se hizo con los números fue liberarlos de las facturas que los ocupaban sin CAE y asignarlos al comprobante que ARCA tiene autorizado.

**¿Lo que falta es una nota de crédito? Sí, pero no solo eso.** Faltan:
1. **3 NC B** que anulan los duplicados del grupo B. Para el 3053, es una NC B a Pérez Osán por $90.000,01, asociada a la FB 2-3053.
2. **6 facturas nuevas con CAE.** Las facturas originales de esas 6 ventas nunca fueron autorizadas por ARCA, así que **esas ventas hoy no están facturadas fiscalmente**. Entre ellas está la de María Belén Selis.

---

## 5. Qué ya se hizo

### Corrección en Odoo, aplicada en producción el 14/12/2026 a las 15:14 (hora Argentina)
Solo en Odoo; **no se envió nada a ARCA**.
- **Grupo A:** se cargó el CAE y la fecha de ARCA en las facturas 99, 732 y 912.
- **Grupo C:** se publicaron las facturas reales de Nieva, Sebastián y Lety con su número y CAE de ARCA.
- **Grupo B:** se registraron en Odoo los 3 duplicados de ARCA, como copia de la factura válida de cada venta, con el CAE de ARCA. Aparecen como **"Sin pagar"**, y así tienen que quedar hasta que la NC los cancele. Las copias no están vinculadas al pedido de venta.
- **Las 6 facturas que ocupaban esos números sin CAE quedaron en borrador, sin número ("/")**, a la espera de que se vuelvan a emitir.
- **Cada factura modificada tiene una nota en el chatter** que explica el cambio, con la referencia "Auditoría FB 2-3053".

**Estado verificado:** los 9 números coinciden hoy entre Odoo y ARCA en receptor, importes y CAE. La última factura B es la 3087 y la última NC B es la 1, iguales en ARCA y en Odoo.

### Prueba de la emisión, sin enviar nada a ARCA (15/12)
Se armaron los pedidos exactos que irían a ARCA, sin enviarlos, y después se deshizo todo:

| Comprobante | Cliente | Total | Asociado a | Período de servicio |
|---|---|---|---|---|
| NC B 2-2 | Sofía | $180.000 | FB 2-349 | mayo 2026 |
| NC B 2-3 | Marcelo Casimiro | $48.000,01 | FB 2-356 | mayo 2026 |
| NC B 2-4 | Mariana Pérez Osán | $90.000,01 | FB 2-3053 | nov 2026 |
| FB 2-3088 | Lorena Rodríguez Dagum | $36.000 | — | mayo 2026 |
| FB 2-3089 | Diego Cieri | $168.000 | — | mayo 2026 |
| FB 2-3090 | María Belén Selis | $18.000 | — | nov 2026 |
| FB 2-3091 | Rocío | $42.000 | — | jun 2026 |
| FB 2-3092 | Laila Elizabet Yarade | $18.000 | — | jun 2026 |
| FB 2-3093 | Laura Araceli del Cont | $18.000 | — | sep 2026 |

Los números son orientativos: si entran ventas web antes de emitir, se corren.

---

## 6. Qué falta (en este orden)

1. **Corregir 3 contactos.** Selis, Laila y Laura tienen el tipo de documento 99 ("sin identificar") con un número distinto de 0 (`3251`, `379` y `2`). ARCA lo rechaza: *"10015: Para facturas B … si DocTipo = 99 DocNro debe ser igual a 0"*. Hay que cargar el DNI real o dejar el número vacío. Conviene pedirle el DNI al cliente.
2. **Que el estudio contable defina:**
   - La **fecha** de las 3 NC y las 6 facturas nuevas.
   - Si se **rectifica el IVA** de los meses originales (abril, mayo, junio, agosto, septiembre y noviembre) o se regulariza todo en diciembre.
   - Si está de acuerdo con el procedimiento.
3. **Emitir en ARCA las 3 NC y las 6 facturas.**
   - **Es irreversible:** un comprobante autorizado solo se anula con otro comprobante.
   - **Conviene hacerlo en un horario sin ventas web**, porque comparte el punto de venta 2.
   - **Antes de emitir hay que verificar** que la última factura y la última NC coincidan entre Odoo y ARCA. Si no coinciden, no se emite.
   - Las NC se concilian contra las copias de los duplicados, que quedan saldadas.
   - El pago de Laura del Cont (RE-X 0001-00002346) sigue conciliado con su factura.
4. **Reenviar las 6 facturas nuevas** a cada cliente. No se mandan solas. A Selis hay que avisarle que reemplaza el PDF sin CAE que recibió el 15/11.
5. **No publicar a mano las 6 facturas en borrador.** Al publicarlas, Odoo pediría CAE en ese momento, fuera del procedimiento acordado.

---

## 7. Prevención (todavía no implementada)
- **Módulo de protección para la facturación del eCommerce:**
  - Pedir el CAE en segundo plano y no dentro del pago web.
  - Un bloqueo para que no se pidan dos CAE a la vez para la misma venta.
  - Un control previo contra ARCA del último número autorizado.
- **Aviso por mail o actividad** cuando falle el proceso automático de post-proceso de pagos.
- **Conciliación diaria Odoo vs ARCA** del punto de venta 2.
- **Tema aparte detectado:** hay ventas web con el pago confirmado cuya factura figura "sin pagar", porque no se generó el pago. Queda para revisar por separado.

---

## 8. Borrador de respuesta al cliente

> Hola! Ya tenemos el diagnóstico. En ARCA, la 00002-00003053 **no es una venta nueva**: es un duplicado de la factura de Mariana Pérez Osán (00002-00003052, 14/11, $90.000,01). Al confirmarse ese pago web, el sistema pidió la autorización a ARCA dos veces casi al mismo tiempo. ARCA autorizó las dos, pero en Odoo quedó registrada una sola.
>
> Por eso la factura de María Belén Selis ($18.000) tomó en Odoo el número 3053, que ARCA ya tenía usado. **Nunca fue autorizada y no tiene CAE** (se ve en el pie del PDF), así que no es un comprobante válido.
>
> Revisamos todo el punto de venta 2. El problema es el mismo y aparece en 9 números del año: 3 duplicados en ARCA (incluido el de Pérez Osán), 3 facturas que están bien en ARCA pero quedaron mal registradas en Odoo y 3 donde solo faltaba cargar el CAE en Odoo. Odoo ya quedó alineado con ARCA en esos 9 números.
>
> Para terminar de regularizarlo hay que emitir **3 notas de crédito** por los duplicados de ARCA y **6 facturas nuevas con CAE** para los clientes que hoy tienen una factura sin CAE (entre ellos, María Belén Selis), y reenviárselas.
>
> Para eso necesitamos que el estudio confirme la fecha de esos comprobantes y si se rectifica el IVA de los meses afectados o se regulariza todo en diciembre. También necesitamos el DNI de María Belén Selis, Laila Yarade y Laura del Cont. Además estamos aplicando una protección para que no vuelva a pasar.

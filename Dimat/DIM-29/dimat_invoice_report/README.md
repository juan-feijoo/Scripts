# Dimat - Formato de Factura ARCA (`dimat_invoice_report`)

Módulo para **Odoo 18.0 Enterprise / Odoo.sh** que adapta la representación impresa PDF de comprobantes de venta ARCA (`Facturas A/B/C/E/M`, `Notas de Crédito`, `Notas de Débito` y `FCE MiPyMEs`) al diseño institucional de **Droguería Dimat S.A.**

## Características principales

1. **Aislamiento completo frente a layouts nativos (`Boxed`, `Standard`, etc.):**
   - Incluye un `report.paperformat` propio (`Dimat - Factura A4 ARCA`) asignado a `account.account_invoices` y `account.account_invoices_without_payment`.
   - Neutraliza las grillas y bordes heredados de `web.external_layout_boxed` únicamente en el reporte de facturas, sin afectar presupuestos, órdenes de compra, remitos ni recibos.
2. **Encabezado institucional ARCA en 3 columnas:**
   - Logo, domicilio comercial, localidad/provincia, teléfono, email y condición frente al IVA.
   - Recuadro gris central con letra del comprobante, barra divisoria y código ARCA (`COD. 001`, `COD. 006`, etc.).
   - Título del comprobante, numeración, tipo de ejemplar (`ORIGINAL` / `DUPLICADO` / `TRIPLICADO` vía `l10n_ar_ux`), fecha de emisión, vencimiento y cuadro gris fiscal (`CUIT`, `Ing. Brutos C.M.`, `Inicio de actividades`).
3. **Bloque gris de Cliente y Entrega:**
   - Código de cliente, razón social, domicilio fiscal, código postal/localidad, provincia, condición de IVA, plazo de pago, observaciones (`O.C.`, `ENTREGAR EN:...`, comprobante asociado en NC/ND y términos/notas).
   - Columna derecha con número de **Remitos** asociados (`stock.picking`), CUIT del cliente y dirección/localidad/provincia de entrega.
4. **Detalle con Lotes, Vencimientos y Marca:**
   - Cabecera negra tipo cápsula redondeada (`CODIGO | DESCRIPCIÓN | CANTIDAD | PRECIO UNITARIO | TOTAL`).
   - Limpieza automática de prefijos `[Marca]` y `[Código]` en la descripción, columna interna alineada para `x_studio_marca` y desglose por lote/vencimiento (`L:... V.dd/MM/yyyy cant`, o `L: V.__/__/____` cuando no posee lote).
   - Marca de agua institucional centrada en la zona de ítems y altura mínima para anclar el pie fiscal al fondo de la hoja A4.
5. **Pie Fiscal ARCA y Transparencia Fiscal (Ley 27.743):**
   - Código QR oficial ARCA, `CAE` y `VTO` alineados abajo a la izquierda (más QR de cobro opcional si está configurado en el diario).
   - Importe expresado en letras (`SON Pesos ... CON XX/100`), leyenda `Régimen de transparencia fiscal ley 27743` en comprobantes B/C sin duplicar el símbolo `$`, discriminación de IVA/percepciones en comprobantes A y píldora negra `TOTAL` con recuadro gris de importe.
6. **Limpieza automática al instalar (`post_init_hook`):**
   - Desactiva automáticamente vistas QWeb manuales huérfanas (sin `xml_id`) creadas previamente por pruebas de shell o ajustes manuales (`dimat.invoice_custom_header`, `dimat.report_invoice_document`, `report_invoice_document_remito`) para evitar colisiones de prioridad.

---

## Requisitos de configuración en Odoo

Verificar en **Ajustes → Usuarios y compañías → Compañías → DROGUERIA DIMAT SA** (y/o en el contacto del Punto de Venta AFIP si utilizan direcciones por PdV) que estén completos:

- **Teléfono** y **Correo electrónico**
- **Tipo / N° de Ingresos Brutos** (`l10n_ar_gross_income_number`)
- **Inicio de actividades AFIP** (`l10n_ar_afip_start_date`)

---

## Guía de adaptación para `dimat_fantasy_section` (Renglones OC)

Este módulo **no acopla ni modifica** `dimat_fantasy_section`. La vista `dimat_invoice_report.report_invoice_document_dimat` hereda `l10n_ar.report_invoice_document` con `priority="25"` y expone anclas con atributo `name` dentro de `<tbody class="invoice_tbody">` sobre la nueva estructura de **5 columnas** (`CODIGO | DESCRIPCIÓN | CANTIDAD | PRECIO UNITARIO | TOTAL`).

Para adaptar `dimat_fantasy_section` al nuevo formato de factura:

1. Agregar `'dimat_invoice_report'` en `depends` de `dimat_fantasy_section/__manifest__.py` (o usar `priority="30"` sobre `l10n_ar.report_invoice_document`).
2. Reemplazar la herencia de `report_invoice_document` en `dimat_fantasy_section` usando los hooks expuestos:

```xml
<template id="report_invoice_document_fantasy_dimat"
          inherit_id="dimat_invoice_report.report_invoice_document_dimat"
          priority="30">
    <!-- 1. Ocultar líneas hijas agrupadas bajo una sección de fantasía -->
    <xpath expr="//tr[@name='dimat_invoice_line_row']" position="attributes">
        <attribute name="t-if">not line.dimat_fantasy_parent_id</attribute>
    </xpath>

    <!-- 2. Renderizar el renglón de fantasía respetando las 5 columnas de Dimat -->
    <xpath expr="//t[@name='dimat_line_section']" position="before">
        <t t-elif="line.display_type == 'line_section' and line.dimat_is_fantasy">
            <t t-set="item_num" t-value="item_num + 1"/>
            <t t-set="dimat_vals" t-value="line._dimat_report_values()"/>
            <td style="text-align: left; padding-left: 8px;">
                <span t-out="line.dimat_renglon or ''"/>
            </td>
            <td>
                <span t-out="item_num"/>- <span t-field="line.name" t-options="{'widget': 'text'}"/>
            </td>
            <td style="text-align: right;">
                <span t-out="line.dimat_fantasy_qty" t-options="{'widget': 'float', 'precision': 2}"/>
            </td>
            <td style="text-align: right;">
                <span t-out="line.dimat_fantasy_price_unit" t-options="{'widget': 'float', 'precision': 4}"/>
            </td>
            <td style="text-align: right; padding-right: 8px;">
                <span t-out="dimat_vals['amount']" t-options="{'widget': 'float', 'precision': 2}"/>
            </td>
        </t>
    </xpath>
</template>
```

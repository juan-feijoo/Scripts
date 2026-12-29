#!/bin/bash
# Pegar completo en el shell de Odoo.sh. Instala ~/tmp/auditoria_apertura_dimat/scripts/05_asientos_complementarios.py
mkdir -p ~/tmp/auditoria_apertura_dimat/scripts && cd ~/tmp/auditoria_apertura_dimat
cat > ~/tmp/auditoria_apertura_dimat/scripts/05_asientos_complementarios.py <<'__EOF_AUDIT__'
# -*- coding: utf-8 -*-
# 05 - Generación de asientos complementarios de apertura al corte 17/12/2026 (Clientes y Proveedores)
# Por defecto corre en DRY_RUN=True (simula creación, posteo y conciliación real en el ORM y hace ROLLBACK).
# Para aplicar definitivamente: DRY_RUN=0 en el comando de odoo-bin shell.

import os
import re

DRY_RUN = os.environ.get('DRY_RUN', '1').strip().lower() not in ('0', 'false', 'no')
INCLUDE_TANGO_CANCELLATIONS = os.environ.get('INCLUDE_CANCELLATIONS', '1').strip().lower() not in ('0', 'false', 'no')
ENTRY_DATE = os.environ.get('ENTRY_DATE', '2026-12-17')

REF_PROV = 'APERTURA-PROVEEDORES-COMP-1712'
REF_CLI = 'APERTURA-CLIENTES-COMP-1712'

NEW_PARTNERS_SPEC = [
    {'cod': 'COMTAN', 'name': 'COM.TAN S. A.', 'vat': '30691499223', 'street': 'MAIPU 636', 'city': 'TANDIL', 'zip': '7000', 'state_code': 'B'},
    {'cod': 'LABO63', 'name': 'LABORATORIOS ROMI SA', 'vat': '30709883166', 'street': 'GUTIERREZ 2937', 'city': 'QUILMES OESTE', 'zip': '1879', 'state_code': 'B'},
]

# Tuplas: (cod, cuit, fallback_pid, amount, maturity, doc_norm, partner_name, label)
PROV_CANDIDATE_NEW = [
    ('BIOD00', '30639277115', 1746, -1981293.93, '2027-01-16', '0000300083681', 'BIODIAGNOSTICO S.A.', 'FAC A0000300083681 | Emi 2026-12-17'),
    ('BIOD00', '30639277115', 1746, -660431.31, '2027-01-16', '0000300083682', 'BIODIAGNOSTICO S.A.', 'FAC A0000300083682 | Emi 2026-12-17'),
    ('CARMEL', '27218928426', 3068, -420475.0, '2027-01-15', '0000200000177', 'ALTAMIRANO ROSANA MABEL', 'FAC A0000200000177 | Emi 2026-12-16'),
    ('DISDEN', '30684693847', 3384, -1457999.9, '2027-01-13', '0000900053382', 'CALAMANTE HORACIO RAMON Y CALAMANTE NORBERTO GERMAN', 'FAC A0000900053382 | Emi 2026-12-14'),
    ('LABO00', '33645293989', 1535, -2438523.97, '2027-01-16', '0000500120878', 'LABORATORIOS BRITANIA S.A.', 'FAC A0000500120878 | Emi 2026-12-17'),
    ('SIST00', '30580337577', 1532, -3177676.46, '2027-01-14', '0000400062598', 'SISTEMAS ANALITICOS', 'FAC A0000400062598 | Emi 2026-12-15'),
    ('VANROS', '30526934853', 1836, -90198.49, '2027-01-16', '0000600017520', 'ERNESTO VAN ROSSUM Y CIA SRL', 'FAC A0000600017520 | Emi 2026-12-17'),
    ('WIEN00', '30522228210', 1533, -1632582.89, '2027-01-16', '0020000115702', 'WIENER LABORATORIOS S.A.I.C.', 'FAC A0020000115702 | Emi 2026-12-17'),
    ('WIEN00', '30522228210', 1533, -11766444.59, '2027-01-16', '0020000115703', 'WIENER LABORATORIOS S.A.I.C.', 'FAC A0020000115703 | Emi 2026-12-17'),
]

# Tuplas: (orig_line_id, orig_balance, delta, maturity, label)
PROV_CANCEL_ITEMS = [
    (2485, -1766641.99, 1766641.99, '2026-12-17', 'Baja O/P Tango 16-17/12: FAC A0000400060414 | Emi 2026-12-15 [AML#2485]'),
    (2506, -2861961.42, 2861961.42, '2026-12-17', 'Baja O/P Tango 16-17/12: FAC A0001200030835 | Emi 2026-12-15 [AML#2506]'),
    (2507, -332151.05, 332151.05, '2026-12-17', 'Baja O/P Tango 16-17/12: FAC A0001200030836 | Emi 2026-12-15 [AML#2507]'),
    (2508, -383088.42, 383088.42, '2026-12-17', 'Baja O/P Tango 16-17/12: FAC A0001200030837 | Emi 2026-12-15 [AML#2508]'),
    (2514, -3048790.15, 3048790.15, '2026-12-17', 'Baja O/P Tango 16-17/12: FAC A0000400062110 | Emi 2026-11-17 [AML#2514]'),
    (2520, -1170157.99, 1170157.99, '2026-12-17', 'Baja O/P Tango 16-17/12: FAC A0020000113242 | Emi 2026-09-10 [AML#2520]'),
    (2525, -1544298.59, 1544298.59, '2026-12-17', 'Baja O/P Tango 16-17/12: FAC A0020000113997 | Emi 2026-10-06 [AML#2525]'),
    (2527, -2000081.55, 2000081.55, '2026-12-17', 'Baja O/P Tango 16-17/12: FAC A0020000114083 | Emi 2026-10-08 [AML#2527]'),
    (2528, -16560548.62, 16560548.62, '2026-12-17', 'Baja O/P Tango 16-17/12: FAC A0020000114084 | Emi 2026-10-08 [AML#2528]'),
    (2529, -6255848.79, 6255848.79, '2026-12-17', 'Baja O/P Tango 16-17/12: FAC A0020000114085 | Emi 2026-10-08 [AML#2529]'),
    (2530, -3697445.13, 3697445.13, '2026-12-17', 'Baja O/P Tango 16-17/12: FAC A0020000114086 | Emi 2026-10-08 [AML#2530]'),
]

# Tuplas: (cod, cuit, fallback_pid, amount, maturity, doc_norm, partner_name, label)
CLI_NEW_ITEMS = [
    ('AMTA00', '30523179760', 1497, 723724.3, '2027-02-14', '0000200014018', 'ASOC.MUTUAL TRANSPORTE AUTOMOTOR', 'FAC B0000200014018 | Emi 2026-12-16'),
    ('BASE00', '30546695014', 1751, 3029719.0, '2026-12-18', '0000200014019', 'HOSP.NAVAL BS.AS. "DR.PEDRO MALLO"', 'FAC B0000200014019 | Emi 2026-12-17'),
    ('BIOCIE', '30710471076', 1946, 1009926.25, '2027-02-14', '0000200034242', 'BIOCIEN SRL', 'FAC A0000200034242 | Emi 2026-12-16'),
    ('CEMIC', '30546128403', 1776, 800957.76, '2027-03-16', '0000200034236', 'CENTRO DE EDUCACION MEDICA E INVESTIGACIONES CLINICAS "NORBE', 'FAC A0000200034236 | Emi 2026-12-16'),
    ('CLIN09', '20169997439', 1640, 1366614.82, '2027-01-31', '0000200034262', 'JESUS SALGUEIRO SAN MARTIN', 'FAC A0000200034262 | Emi 2026-12-17'),
    ('CLIN11', '30546173646', 1642, 550573.75, '2026-12-18', '0000200034264', 'CLINICA BOEDO SOCIEDAD DE RESPONSABILIDAD LIMITADA', 'FAC A0000200034264 | Emi 2026-12-17'),
    ('CLIN12', '30714384429', 1643, 354278.63, '2027-02-13', '0000200034230', 'CLINICA DIM RIVADAVIA S.A.', 'FAC A0000200034230 | Emi 2026-12-15'),
    ('CLIN12', '30714384429', 1643, 161283.1, '2027-02-15', '0000200034251', 'CLINICA DIM RIVADAVIA S.A.', 'FAC A0000200034251 | Emi 2026-12-17'),
    ('CLIN35', '30615349603', 2061, 5977308.56, '2027-02-13', '0000200034231', 'CLIMO SA', 'FAC A0000200034231 | Emi 2026-12-15'),
    ('CLIN35', '30615349603', 2061, 7167461.05, '2027-02-13', '0000200034232', 'CLIMO SA', 'FAC A0000200034232 | Emi 2026-12-15'),
    ('CLIN40', '33636857039', 3418, -12207.47, '2026-12-17', '0000200003000', 'CLINICA COLON S R L', 'NCS A0000200003000 (Neto c/ FAC A0000200034193, REC A0000100007817) | Emi 2026-12-17'),
    ('COMTAN', '30691499223', None, 83157.6, '2027-01-16', '0000200034254', 'COM.TAN S. A.', 'FAC A0000200034254 | Emi 2026-12-17'),
    ('DIAG00', '30710222890', 1749, 815327.64, '2027-01-30', '0000200034235', 'DIAGNOSTICO INTEGRAL BIOQUIMICO S A', 'FAC A0000200034235 | Emi 2026-12-16'),
    ('DIAG00', '30710222890', 1749, 41607.15, '2027-01-31', '0000200034261', 'DIAGNOSTICO INTEGRAL BIOQUIMICO S A', 'FAC A0000200034261 | Emi 2026-12-17'),
    ('DIAG04', '20100874874', 2201, 314409.75, '2027-02-15', '0000200034260', 'PUCCI JORGE EDUARDO ROBERT', 'FAC A0000200034260 | Emi 2026-12-17'),
    ('DIAP00', '20214688000', 1545, 851960.03, '2027-01-15', '0000200034238', 'EIRAS DIEGO FERNANDO', 'FAC A0000200034238 | Emi 2026-12-16'),
    ('DOCTUS', '30707735259', 1835, 7586881.44, '2027-02-14', '0000200034239', 'DOCTUS DIAGNOSTICO S.R.L.', 'FAC A0000200034239 | Emi 2026-12-16'),
    ('ESPA00', '33545977309', 1508, 439829.2, '2027-02-13', '0000200034234', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'FAC A0000200034234 | Emi 2026-12-15'),
    ('ESPA00', '33545977309', 1508, 206803.22, '2027-02-14', '0000200034240', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'FAC A0000200034240 | Emi 2026-12-16'),
    ('ESPA00', '33545977309', 1508, 540274.22, '2027-02-14', '0000200034241', 'ASOC.ESPAÑOLA DE SOCORROS MUTUOS Y BENEFICENCIA', 'FAC A0000200034241 | Emi 2026-12-16'),
    ('FACU01', '30546666561', 1619, 337910.67, '2027-01-15', '0000200014016', 'UNIVERSIDAD DE BUENOS AIRES (FACULTAD DE CS. VET.)', 'FAC B0000200014016 | Emi 2026-12-16'),
    ('HOSP26', '33545854509', 1708, 429750.41, '2027-01-15', '0000200034247', 'HOSPITAL ITALIANO DE LA PLATA ASOCIACIONDE SOCORROS MUTUOS Y', 'FAC A0000200034247 | Emi 2026-12-16'),
    ('HOSP90', '30545867679', 2104, 127759.74, '2027-01-16', '0000200034250', 'SOC. ITALIANA DE BENEFICENCIA EN BS. AS.', 'FAC A0000200034250 | Emi 2026-12-17'),
    ('LABN00', '30707186131', 1501, 2777616.68, '2027-02-15', '0000200034263', 'LAB-NET BIOQ.ACREDITADA S.R.L.', 'FAC A0000200034263 | Emi 2026-12-17'),
    ('LABO02', '30715481193', 1634, 465162.75, '2027-01-15', '0000200034246', 'LABORATORIOS DRAS.SGARBI Y RISSO SOCIEDAD SIMPLE', 'FAC A0000200034246 | Emi 2026-12-16'),
    ('LABO62', '30714334723', 3457, 354278.63, '2027-01-14', '0000200034228', 'ADROGUE IMAGENES S.R.L.', 'FAC A0000200034228 | Emi 2026-12-15'),
    ('LABO62', '30714334723', 3457, 229265.4, '2027-02-15', '0000200034255', 'ADROGUE IMAGENES S.R.L.', 'FAC A0000200034255 | Emi 2026-12-17'),
    ('LABO63', '30709883166', None, 345692.16, '2027-01-16', '0000200034259', 'LABORATORIOS ROMI SA', 'FAC A0000200034259 | Emi 2026-12-17'),
    ('LUMA00', '30663787213', 1496, 29339674.28, '2027-01-15', '0000200034245', 'DROGUERIA LUMA S.A.', 'FAC A0000200034245 (Neto c/ REC A0000100007839) | Emi 2026-12-16'),
    ('LUMA00', '30663787213', 1496, 4655044.19, '2027-01-16', '0000200034248', 'DROGUERIA LUMA S.A.', 'FAC A0000200034248 | Emi 2026-12-17'),
    ('MARP01', '30699660376', 1624, 135998.43, '2027-02-13', '0000200034233', 'MARPAMA S.A.', 'FAC A0000200034233 | Emi 2026-12-15'),
    ('MARP01', '30699660376', 1624, 117205.44, '2027-02-15', '0000200034258', 'MARPAMA S.A.', 'FAC A0000200034258 | Emi 2026-12-17'),
    ('MARZ00', '30664615424', 1510, 1252652.44, '2027-01-15', '0000200014017', 'ENTE DESCENTRALIZADO HOSP.A.MARZETTI', 'FAC B0000200014017 | Emi 2026-12-16'),
    ('MILI00', '30546690519', 1515, 5251099.0, '2026-12-17', '0000200014012', 'CONTADURIA GENERAL DEL EJERCITO', 'FAC B0000200014012 | Emi 2026-12-16'),
    ('MILI00', '30546690519', 1515, 108364.0, '2026-12-17', '0000200014013', 'CONTADURIA GENERAL DEL EJERCITO', 'FAC B0000200014013 | Emi 2026-12-16'),
    ('MILI00', '30546690519', 1515, 1168923.0, '2026-12-18', '0000200014029', 'CONTADURIA GENERAL DEL EJERCITO', 'FAC B0000200014029 | Emi 2026-12-17'),
    ('MORGUE', '30700876116', 1828, 363888.42, '2026-12-26', '0000200014014', 'CORTE SUPREMA DE JUSTICIA DE LA NACION', 'FAC B0000200014014 | Emi 2026-12-16'),
    ('MORGUE', '30700876116', 1828, 432089.0, '2026-12-26', '0000200014015', 'CORTE SUPREMA DE JUSTICIA DE LA NACION', 'FAC B0000200014015 | Emi 2026-12-16'),
    ('MUNI15', '30999108047', 1679, 1276383.54, '2027-01-16', '0000200014027', 'MUNICIPALIDAD DE CAÑUELAS', 'FAC B0000200014027 | Emi 2026-12-17'),
    ('NAVA01', '30546695014', 1751, 3359740.0, '2026-12-18', '0000200014020', 'HOSP.NAVAL BS.AS. "DR.PEDRO MALLO"', 'FAC B0000200014020 | Emi 2026-12-17'),
    ('NAVA01', '30546695014', 1751, 3782370.0, '2026-12-18', '0000200014021', 'HOSP.NAVAL BS.AS. "DR.PEDRO MALLO"', 'FAC B0000200014021 | Emi 2026-12-17'),
    ('NEFROM', '30663128716', 2012, 179972.89, '2027-01-16', '0000200014025', 'NEFROMAT S A', 'FAC B0000200014025 | Emi 2026-12-17'),
    ('OSPA00', '30639760347', 1565, 153233.55, '2027-02-15', '0000200014024', 'O.S.P.A.C.A.', 'FAC B0000200014024 | Emi 2026-12-17'),
    ('OSPE00', '30599659702', 1567, -20000.0, '2026-12-17', '0000200001765', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 'N/C B0000200001765 (Neto c/ FAC B0000200013308, REC A0000100016667) | Emi 2026-12-17'),
    ('OSPE00', '30599659702', 1567, 235180.0, '2027-01-16', '0000200014022', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 'FAC B0000200014022 | Emi 2026-12-17'),
    ('OSPE00', '30599659702', 1567, 1862160.0, '2027-01-16', '0000200014023', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 'FAC B0000200014023 | Emi 2026-12-17'),
    ('OSPE00', '30599659702', 1567, 3602285.0, '2027-01-16', '0000200014026', 'O.S. DEL PERS.DE EDIF.RENTA Y HORIZ. DE CABA Y GBA', 'FAC B0000200014026 | Emi 2026-12-17'),
    ('RGA', '30718686616', 2173, 2926890.72, '2027-01-16', '0000200034253', 'RGA CONSULAB SRL', 'FAC A0000200034253 | Emi 2026-12-17'),
    ('ROSS00', '20172191771', 1568, 850940.69, '2027-02-15', '0000200034256', 'ROSSI GUILLERMO', 'FAC A0000200034256 | Emi 2026-12-17'),
    ('SABERN', '30572236907', 1742, 403943.8, '2027-02-14', '0000200034243', 'SANATORIO BERNAL SOCIEDAD DE RESPONSABILIDAD LIMITADA', 'FAC A0000200034243 | Emi 2026-12-16'),
    ('SANA20', '30663434191', 1788, 1062341.28, '2026-12-18', '0000200034249', 'SILVER CROSS AMERICA INC. S.A.', 'FAC A0000200034249 | Emi 2026-12-17'),
    ('SANA27', '30716563975', 2234, 3828376.66, '2027-01-14', '0000200034229', 'SANTAMARIA S.A.S', 'FAC A0000200034229 | Emi 2026-12-15'),
    ('SIST03', '30642532932', 2103, 2069068.0, '2027-02-15', '0000200014028', 'SISTEMA INTEGRADO DE SALUD PUBLICA', 'FAC B0000200014028 | Emi 2026-12-17'),
    ('VELI00', '30717341283', 1856, 267061.77, '2027-01-16', '0000200034257', 'VELIBO SUPPLIES', 'FAC A0000200034257 | Emi 2026-12-17'),
    ('VETE00', '33709250529', 1552, 262012.12, '2027-01-16', '0000200034252', 'KAWELL S.A.', 'FAC A0000200034252 | Emi 2026-12-17'),
]

# Tuplas: (orig_line_id, orig_balance, delta, maturity, label)
CLI_PARTIAL_ITEMS = [
    (1516, 379392.0, -371712.0, '2026-12-17', 'Ajuste Tango 16-17/12 (REC A0000100007841 (2026-12-17)) s/ FAC A0000200033126 | Emi 2026-09-22 [AML#1516]'),
    (1517, 712127.01, -697711.48, '2026-12-17', 'Ajuste Tango 16-17/12 (REC A0000100007841 (2026-12-17)) s/ FAC A0000200033127 | Emi 2026-09-22 [AML#1517]'),
    (1713, 1238087.5, -434511.0, '2026-12-17', 'Ajuste Tango 16-17/12 (NCS A0000200002999 (2026-12-16)) s/ FAC A0000200033630 | Emi 2026-10-29 [AML#1713]'),
]

CLI_CANCEL_ITEMS = [
    (1312, 328230.0, -328230.0, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013876 | Emi 2026-11-12 [AML#1312]'),
    (1313, 87281.99, -87281.99, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013881 | Emi 2026-11-12 [AML#1313]'),
    (1314, 350999.83, -350999.83, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013908 | Emi 2026-11-18 [AML#1314]'),
    (1315, 761834.33, -761834.33, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013909 | Emi 2026-11-18 [AML#1315]'),
    (1316, 436397.98, -436397.98, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013930 | Emi 2026-11-24 [AML#1316]'),
    (1333, 1114851.0, -1114851.0, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013994 | Emi 2026-12-11 [AML#1333]'),
    (1334, 6950910.81, -6950910.81, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013544 | Emi 2026-09-11 [AML#1334]'),
    (1335, 445998.26, -445998.26, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013566 | Emi 2026-09-16 [AML#1335]'),
    (1336, 350402.69, -350402.69, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013582 | Emi 2026-09-18 [AML#1336]'),
    (1337, 27467.0, -27467.0, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013585 | Emi 2026-09-18 [AML#1337]'),
    (1338, 141205.79, -141205.79, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013604 | Emi 2026-09-23 [AML#1338]'),
    (1339, 632511.14, -632511.14, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013616 | Emi 2026-09-25 [AML#1339]'),
    (1340, 2196820.53, -2196820.53, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013724 | Emi 2026-10-16 [AML#1340]'),
    (1341, 1412047.45, -1412047.45, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013745 | Emi 2026-10-19 [AML#1341]'),
    (1404, 703590.06, -703590.06, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033733 | Emi 2026-11-04 [AML#1404]'),
    (1434, 35106.27, -35106.27, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200034173 | Emi 2026-12-10 [AML#1434]'),
    (1451, 151781.5, -151781.5, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033906 | Emi 2026-11-18 [AML#1451]'),
    (1452, 718195.43, -718195.43, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033936 | Emi 2026-11-20 [AML#1452]'),
    (1453, 495753.7, -495753.7, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033960 | Emi 2026-11-24 [AML#1453]'),
    (1469, 3902520.55, -3902520.55, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033309 | Emi 2026-10-05 [AML#1469]'),
    (1470, 5098253.77, -5098253.77, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033310 | Emi 2026-10-05 [AML#1470]'),
    (1471, 224803.99, -224803.99, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033321 | Emi 2026-10-05 [AML#1471]'),
    (1472, 378532.44, -378532.44, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033322 | Emi 2026-10-05 [AML#1472]'),
    (1473, 111101.76, -111101.76, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033403 | Emi 2026-10-13 [AML#1473]'),
    (1474, 160818.38, -160818.38, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033545 | Emi 2026-10-22 [AML#1474]'),
    (1508, 39709.78, -39709.78, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200034180 | Emi 2026-12-11 [AML#1508]'),
    (1509, 994370.97, -994370.97, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200034185 | Emi 2026-12-11 [AML#1509]'),
    (1511, 499166.37, -499166.37, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033609 | Emi 2026-10-27 [AML#1511]'),
    (1514, 379392.0, -379392.0, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033057 | Emi 2026-09-16 [AML#1514]'),
    (1515, 337744.17, -337744.17, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033058 | Emi 2026-09-16 [AML#1515]'),
    (1528, 951425.09, -951425.09, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033903 | Emi 2026-11-18 [AML#1528]'),
    (1568, 3803107.18, -3803107.18, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033218 | Emi 2026-09-28 [AML#1568]'),
    (1569, 1716470.67, -1716470.67, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033272 | Emi 2026-10-01 [AML#1569]'),
    (1570, 1345391.17, -1345391.17, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033295 | Emi 2026-10-02 [AML#1570]'),
    (1571, -26966.06, 26966.06, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: REC A0000100013094 | Emi 2024-02-07 [AML#1571]'),
    (1572, -390450.06, 390450.06, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: N/C A0000200002681 | Emi 2025-11-13 [AML#1572]'),
    (1585, 129245.07, -129245.07, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200032924 | Emi 2026-09-08 [AML#1585]'),
    (1586, 60586.02, -60586.02, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200032932 | Emi 2026-09-08 [AML#1586]'),
    (1587, 133414.15, -133414.15, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033246 | Emi 2026-09-29 [AML#1587]'),
    (1588, 245085.75, -245085.75, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033247 | Emi 2026-09-29 [AML#1588]'),
    (1589, 97038.13, -97038.13, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033248 | Emi 2026-09-29 [AML#1589]'),
    (1590, 6724.44, -6724.44, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033249 | Emi 2026-09-29 [AML#1590]'),
    (1612, 158265.05, -158265.05, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013878 | Emi 2026-11-12 [AML#1612]'),
    (1665, 1183380.0, -1183380.0, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200034022 | Emi 2026-11-30 [AML#1665]'),
    (1797, 1041321.0, -1041321.0, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033855 | Emi 2026-11-16 [AML#1797]'),
    (1902, 380852.69, -380852.69, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033978 | Emi 2026-11-25 [AML#1902]'),
    (1903, 198976.43, -198976.43, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200034161 | Emi 2026-12-10 [AML#1903]'),
    (1904, 574007.88, -574007.88, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200034227 | Emi 2026-12-15 [AML#1904]'),
    (1905, 927794.95, -927794.95, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033748 (Neto c/ NCS A0000200002997) | Emi 2026-11-04 [AML#1905]'),
    (1988, 508892.37, -508892.37, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200034088 | Emi 2026-12-03 [AML#1988]'),
    (1989, 955318.88, -955318.88, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200034119 | Emi 2026-12-04 [AML#1989]'),
    (2000, 3509699.38, -3509699.38, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033802 | Emi 2026-11-10 [AML#2000]'),
    (2001, 4497669.5, -4497669.5, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033670 | Emi 2026-11-02 [AML#2001]'),
    (2002, 444842.98, -444842.98, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033691 | Emi 2026-11-02 [AML#2002]'),
    (2134, 24898440.0, -24898440.0, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013734 | Emi 2026-10-19 [AML#2134]'),
    (2135, 32012280.0, -32012280.0, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013735 | Emi 2026-10-19 [AML#2135]'),
    (2136, 16687410.0, -16687410.0, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013855 | Emi 2026-11-05 [AML#2136]'),
    (2137, 24898440.0, -24898440.0, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013856 | Emi 2026-11-05 [AML#2137]'),
    (2227, 972382.18, -972382.18, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013926 | Emi 2026-11-24 [AML#2227]'),
    (2331, 2184963.25, -2184963.25, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033411 | Emi 2026-10-13 [AML#2331]'),
    (2332, 1781929.97, -1781929.97, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033714 | Emi 2026-11-03 [AML#2332]'),
    (2346, 90722.53, -90722.53, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033479 | Emi 2026-10-16 [AML#2346]'),
    (2366, 4375129.62, -4375129.62, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200034181 | Emi 2026-12-11 [AML#2366]'),
    (2453, 43370.95, -43370.95, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC B0000200013993 | Emi 2026-12-11 [AML#2453]'),
    (2456, 346258.53, -346258.53, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200034190 | Emi 2026-12-11 [AML#2456]'),
    (2457, 114345.0, -114345.0, '2026-12-17', 'Baja cobro/aplic. Tango 16-17/12: FAC A0000200033862 | Emi 2026-11-16 [AML#2457]'),
]


def norm_doc(s):
    s = str(s or '').strip()
    if not s:
        return ''
    digits = re.sub(r'\D', '', s)
    if '-' in s:
        parts = s.split('-')
        return re.sub(r'\D', '', parts[0]).zfill(5) + re.sub(r'\D', '', parts[1]).zfill(8)
    return digits[-13:] if len(digits) >= 13 else digits.zfill(13)


company = get_company()
mode_label = 'DRY-RUN (SIMULACIÓN CON ROLLBACK)' if DRY_RUN else 'EJECUCIÓN REAL (CON COMMIT)'
h('05 - ASIENTOS COMPLEMENTARIOS CORTE 17/12 [%s] (%s)' % (mode_label, company.display_name))
print('Parámetros: DRY_RUN=%s | INCLUDE_TANGO_CANCELLATIONS=%s | ENTRY_DATE=%s' % (
    DRY_RUN, INCLUDE_TANGO_CANCELLATIONS, ENTRY_DATE))

existing_comp = env['account.move'].with_company(company).search([
    ('company_id', '=', company.id),
    ('ref', 'in', [REF_PROV, REF_CLI]),
    ('state', '!=', 'cancel'),
])
if existing_comp:
    raise RuntimeError('ABORTADO: Ya existen asientos complementarios activos: %s' % [
        (m.id, m.name, m.ref, m.state) for m in existing_comp
    ])

misc1 = env['account.move'].with_company(company).search([
    ('company_id', '=', company.id), ('name', '=', 'MISC/26-27/12/0001'), ('state', '=', 'posted')
], limit=1)
misc2 = env['account.move'].with_company(company).search([
    ('company_id', '=', company.id), ('name', '=', 'MISC/26-27/12/0002'), ('state', '=', 'posted')
], limit=1)
if not misc1 or not misc2:
    raise RuntimeError('No se encontraron MISC/26-27/12/0001 y MISC/26-27/12/0002 publicados.')

journal = misc1.journal_id
acc_cli = env['account.account'].with_company(company).browse(1115)
acc_prov = env['account.account'].with_company(company).browse(1211)
acc_bridge = env['account.account'].with_company(company).browse(1592)
assert acc_cli.code == '1.1.3.01.010', 'Código inesperado acc_cli: %s' % acc_cli.code
assert acc_prov.code == '2.1.1.01.010', 'Código inesperado acc_prov: %s' % acc_prov.code
assert acc_bridge.code == '6.0.0.00.030', 'Código inesperado acc_bridge: %s' % acc_bridge.code

# 1. Asegurar existencia de los 2 clientes nuevos del 17/12 (COMTAN y LABO63)
sub('1. Verificación / alta de contactos nuevos del 17/12')
cuit_id_type = env['l10n_latam.identification.type'].search([('name', '=', 'CUIT')], limit=1)
ri_resp = (
    env['l10n_ar.afip.responsibility.type'].search([('code', '=', '1')], limit=1)
    or env['l10n_ar.afip.responsibility.type'].search([('name', 'ilike', 'Responsable Inscripto')], limit=1)
)
ar_country = env.ref('base.ar', raise_if_not_found=False) or env['res.country'].search([('code', '=', 'AR')], limit=1)

created_partners = {}
for sp in NEW_PARTNERS_SPEC:
    p = env['res.partner'].with_context(active_test=False).search([
        '|', ('vat', 'in', [sp['vat'], '%s-%s-%s' % (sp['vat'][:2], sp['vat'][2:10], sp['vat'][10:])]),
             ('ref', '=', sp['cod']),
    ], limit=1)
    if p:
        print('  Contacto ya existente para %s: id=%s %s (vat=%s)' % (sp['cod'], p.id, p.name, p.vat))
        created_partners[sp['cod']] = p.id
    else:
        st = env['res.country.state'].search([
            ('country_id', '=', ar_country.id), ('code', '=', sp['state_code'])
        ], limit=1)
        vals = {
            'name': sp['name'],
            'ref': sp['cod'],
            'company_type': 'company',
            'vat': sp['vat'],
            'street': sp['street'],
            'city': sp['city'],
            'zip': sp['zip'],
            'country_id': ar_country.id if ar_country else False,
            'state_id': st.id if st else False,
            'customer_rank': 1,
        }
        if cuit_id_type:
            vals['l10n_latam_identification_type_id'] = cuit_id_type.id
        if ri_resp:
            vals['l10n_ar_afip_responsibility_type_id'] = ri_resp.id
        new_p = env['res.partner'].create(vals)
        created_partners[sp['cod']] = new_p.id
        print('  [CREADO] id=%s | ref=%s | vat=%s | name=%s' % (new_p.id, new_p.ref, new_p.vat, new_p.name))


def resolve_live_partner(cod, cuit, fallback_pid):
    if fallback_pid:
        p_ref = env['res.partner'].search([('ref', '=', cod)], limit=1)
        if p_ref and (not cuit or re.sub(r'\D', '', p_ref.vat or '') in ('', cuit)):
            return p_ref.id
        return fallback_pid
    if cod in created_partners:
        return created_partners[cod]
    p = env['res.partner'].search([('vat', 'ilike', cuit)], limit=1)
    if p:
        return p.id
    raise RuntimeError('No se pudo resolver partner para cod=%s cuit=%s' % (cod, cuit))


# 2. Detectar EN VIVO facturas ya cargadas en Odoo (publicadas o borrador)
sub('2. Chequeo en vivo de facturas de compras y ventas cargadas en Odoo')
live_in_bills = env['account.move'].with_company(company).search([
    ('company_id', '=', company.id),
    ('move_type', 'in', ('in_invoice', 'in_refund')),
    ('state', '!=', 'cancel'),
])
loaded_in_keys = set()
for b in live_in_bills:
    p_vat = re.sub(r'\D', '', b.partner_id.vat or '')
    cands = [b.ref, b.name if b.name != '/' else '']
    if has_field('account.move', 'l10n_latam_document_number'):
        cands.insert(0, b.l10n_latam_document_number)
    for raw_dn in cands:
        dn = norm_doc(raw_dn)
        if dn and dn != '0000000000000':
            loaded_in_keys.add((p_vat, dn))
            loaded_in_keys.add(('', dn))
print('  Facturas proveedor activas (posted+draft) en Odoo: %s' % len(live_in_bills))

live_out_invs = env['account.move'].with_company(company).search([
    ('company_id', '=', company.id),
    ('move_type', 'in', ('out_invoice', 'out_refund')),
    ('state', '!=', 'cancel'),
])
loaded_out_keys = set()
for inv in live_out_invs:
    p_vat = re.sub(r'\D', '', inv.partner_id.vat or '')
    cands = [inv.ref, inv.name if inv.name != '/' else '']
    if has_field('account.move', 'l10n_latam_document_number'):
        cands.insert(0, inv.l10n_latam_document_number)
    for raw_dn in cands:
        dn = norm_doc(raw_dn)
        if dn and dn != '0000000000000':
            loaded_out_keys.add((p_vat, dn))
            loaded_out_keys.add(('', dn))
print('  Facturas cliente activas (posted+draft) en Odoo: %s' % len(live_out_invs))

# 3. Construir y publicar APERTURA-PROVEEDORES-COMP-1712
sub('3. Construcción de %s' % REF_PROV)
prov_cmds = []
prov_reconcile_map = {}
prov_added_cnt = 0
prov_skipped_cnt = 0

for cod, cuit, fpid, amount, maturity, doc_norm, pname, label in PROV_CANDIDATE_NEW:
    if (cuit, doc_norm) in loaded_in_keys or ('', doc_norm) in loaded_in_keys:
        prov_skipped_cnt += 1
        print('  [SKIP - YA SUBIDA COMO FACTURA EN ODOO] %s | %s | %.2f' % (pname, label, amount))
        continue
    pid = resolve_live_partner(cod, cuit, fpid)
    amt = round(amount, 2)
    prov_cmds.append((0, 0, {
        'account_id': acc_prov.id,
        'partner_id': pid,
        'name': label,
        'date_maturity': maturity or ENTRY_DATE,
        'debit': round(amt, 2) if amt > 0 else 0.0,
        'credit': round(-amt, 2) if amt < 0 else 0.0,
    }))
    prov_added_cnt += 1
    print('  [ADD PROV] pid=%s %s | %s | %.2f' % (pid, pname, label, amt))

if INCLUDE_TANGO_CANCELLATIONS:
    for orig_lid, orig_bal, delta, maturity, label in PROV_CANCEL_ITEMS:
        orig_l = env['account.move.line'].browse(orig_lid)
        if not orig_l.exists() or orig_l.move_id.id != misc2.id:
            raise RuntimeError('Línea original %s no pertenece a MISC/0002' % orig_lid)
        if orig_l.reconciled or abs(orig_l.amount_residual - orig_bal) > 0.02:
            print('  !! ADVERTENCIA: línea %s (%s) ya tiene pago/conciliación en Odoo (residual=%.2f vs orig=%.2f). Se omite baja.' % (
                orig_l.id, orig_l.name, orig_l.amount_residual, orig_bal))
            continue
        amt = round(delta, 2)
        tag = '[AML#%s]' % orig_l.id
        prov_cmds.append((0, 0, {
            'account_id': orig_l.account_id.id,
            'partner_id': orig_l.partner_id.id,
            'name': label,
            'date_maturity': maturity,
            'debit': round(amt, 2) if amt > 0 else 0.0,
            'credit': round(-amt, 2) if amt < 0 else 0.0,
        }))
        prov_reconcile_map[tag] = orig_l

prov_net = round(sum(c[2]['debit'] - c[2]['credit'] for c in prov_cmds), 2)
if prov_cmds:
    prov_cmds.append((0, 0, {
        'account_id': acc_bridge.id,
        'partner_id': False,
        'name': 'Contrapartida %s' % REF_PROV,
        'debit': round(-prov_net, 2) if prov_net < 0 else 0.0,
        'credit': round(prov_net, 2) if prov_net > 0 else 0.0,
    }))
    move_prov = env['account.move'].with_company(company).create({
        'company_id': company.id,
        'move_type': 'entry',
        'journal_id': journal.id,
        'date': ENTRY_DATE,
        'ref': REF_PROV,
        'line_ids': prov_cmds,
    })
    move_prov.action_post()
    print('  -> Asiento Proveedores publicado: id=%s | name=%s | ref=%s | líneas=%s | contrapartida_6.0.0.00.030=%.2f' % (
        move_prov.id, move_prov.name, move_prov.ref, len(move_prov.line_ids), -prov_net))
    rec_ok_prov = 0
    for l in move_prov.line_ids:
        for tag, orig_l in prov_reconcile_map.items():
            if tag in (l.name or ''):
                (orig_l + l).reconcile()
                rec_ok_prov += 1
                break
    print('  -> Conciliadas %s/%s bajas de O/P Tango 16-17/12 contra MISC/26-27/12/0002 (nuevas=%s, omitidas=%s)' % (
        rec_ok_prov, len(prov_reconcile_map), prov_added_cnt, prov_skipped_cnt))

# 4. Construir y publicar APERTURA-CLIENTES-COMP-1712
sub('4. Construcción de %s' % REF_CLI)
cli_cmds = []
cli_reconcile_map = {}
cli_added_cnt = 0
cli_skipped_cnt = 0

for cod, cuit, fpid, amount, maturity, doc_norm, pname, label in CLI_NEW_ITEMS:
    if (cuit, doc_norm) in loaded_out_keys or ('', doc_norm) in loaded_out_keys:
        cli_skipped_cnt += 1
        print('  [SKIP - YA EMITIDA EN ODOO] %s | %s | %.2f' % (pname, label, amount))
        continue
    pid = resolve_live_partner(cod, cuit, fpid)
    amt = round(amount, 2)
    cli_cmds.append((0, 0, {
        'account_id': acc_cli.id,
        'partner_id': pid,
        'name': label,
        'date_maturity': maturity or ENTRY_DATE,
        'debit': round(amt, 2) if amt > 0 else 0.0,
        'credit': round(-amt, 2) if amt < 0 else 0.0,
    }))
    cli_added_cnt += 1

if INCLUDE_TANGO_CANCELLATIONS:
    for orig_lid, orig_bal, delta, maturity, label in (CLI_PARTIAL_ITEMS + CLI_CANCEL_ITEMS):
        orig_l = env['account.move.line'].browse(orig_lid)
        if not orig_l.exists() or orig_l.move_id.id != misc1.id:
            raise RuntimeError('Línea original %s no pertenece a MISC/0001' % orig_lid)
        if orig_l.reconciled or abs(orig_l.amount_residual - orig_bal) > 0.02:
            print('  !! ADVERTENCIA: línea %s (%s) ya tiene pago/conciliación en Odoo (residual=%.2f vs orig=%.2f). Se omite ajuste.' % (
                orig_l.id, orig_l.name, orig_l.amount_residual, orig_bal))
            continue
        amt = round(delta, 2)
        tag = '[AML#%s]' % orig_l.id
        cli_cmds.append((0, 0, {
            'account_id': orig_l.account_id.id,
            'partner_id': orig_l.partner_id.id,
            'name': label,
            'date_maturity': maturity,
            'debit': round(amt, 2) if amt > 0 else 0.0,
            'credit': round(-amt, 2) if amt < 0 else 0.0,
        }))
        cli_reconcile_map[tag] = orig_l

cli_net = round(sum(c[2]['debit'] - c[2]['credit'] for c in cli_cmds), 2)
if cli_cmds:
    cli_cmds.append((0, 0, {
        'account_id': acc_bridge.id,
        'partner_id': False,
        'name': 'Contrapartida %s' % REF_CLI,
        'debit': round(-cli_net, 2) if cli_net < 0 else 0.0,
        'credit': round(cli_net, 2) if cli_net > 0 else 0.0,
    }))
    move_cli = env['account.move'].with_company(company).create({
        'company_id': company.id,
        'move_type': 'entry',
        'journal_id': journal.id,
        'date': ENTRY_DATE,
        'ref': REF_CLI,
        'line_ids': cli_cmds,
    })
    move_cli.action_post()
    print('  -> Asiento Clientes publicado: id=%s | name=%s | ref=%s | líneas=%s | contrapartida_6.0.0.00.030=%.2f' % (
        move_cli.id, move_cli.name, move_cli.ref, len(move_cli.line_ids), -cli_net))
    rec_ok_cli = 0
    for l in move_cli.line_ids:
        for tag, orig_l in cli_reconcile_map.items():
            if tag in (l.name or ''):
                (orig_l + l).reconcile()
                rec_ok_cli += 1
                break
    print('  -> Conciliados %s/%s ajustes/bajas de Tango 16-17/12 contra MISC/26-27/12/0001 (nuevos=%s, omitidos=%s)' % (
        rec_ok_cli, len(cli_reconcile_map), cli_added_cnt, cli_skipped_cnt))

# 5. Control de cuadratura contable resultante
sub('5. Control de cuadratura post-ejecución')
for acc, label, tango_ref in [
    (acc_cli, 'CLIENTES (1.1.3.01.010)', 2726711545.50),
    (acc_prov, 'PROVEEDORES (2.1.1.01.010)', -506779650.61),
]:
    lines = env['account.move.line'].with_company(company).search([
        ('company_id', '=', company.id),
        ('parent_state', '=', 'posted'),
        ('account_id', '=', acc.id),
    ])
    tot_bal = round(sum(lines.mapped('balance')), 2)
    tot_res = round(sum(lines.mapped('amount_residual')), 2)
    open_cnt = len(lines.filtered(lambda x: not x.reconciled))
    opening_lines = lines.filtered(lambda x: x.move_id.ref in (
        'APERTURA-CLIENTES', 'APERTURA-PROVEEDORES', REF_CLI, REF_PROV
    ))
    open_bal_only = round(sum(opening_lines.mapped('balance')), 2)
    post_cut_lines = lines - opening_lines
    post_cut_bal = round(sum(post_cut_lines.mapped('balance')), 2)
    print('  %s:' % label)
    print('    Saldo Asientos Apertura (MISC + COMP): %18.2f' % open_bal_only)
    print('    Movimientos en Odoo (facturas/pagos):  %18.2f (%s apuntes)' % (post_cut_bal, len(post_cut_lines)))
    print('    Saldo Total Contable Actual en Odoo:   %18.2f (residual abierto=%.2f en %s apuntes abiertos)' % (
        tot_bal, tot_res, open_cnt))
    print('    Referencia Saldos Tango al 17/12:      %18.2f' % tango_ref)

if DRY_RUN:
    env.cr.rollback()
    h('FIN DRY-RUN: Se ejecutó env.cr.rollback(). NADA FUE GUARDADO EN LA BASE.')
    print('Para aplicar definitivamente, ejecutar con DRY_RUN=0')
else:
    env.cr.commit()
    h('FIN EJECUCIÓN REAL: Se ejecutó env.cr.commit(). CAMBIOS GUARDADOS EXITOSAMENTE.')
__EOF_AUDIT__
sed -i 's/\r$//' ~/tmp/auditoria_apertura_dimat/scripts/05_asientos_complementarios.py
md5sum ~/tmp/auditoria_apertura_dimat/scripts/05_asientos_complementarios.py

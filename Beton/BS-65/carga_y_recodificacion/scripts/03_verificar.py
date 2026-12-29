# -*- coding: utf-8 -*-
"""Verificación post-carga (SOLO LECTURA)."""
from collections import Counter

print('=' * 100)
print('03 - VERIFICACIÓN POST-CARGA (SOLO LECTURA)')
print('=' * 100)

PT = env['product.template']
activos = PT.search([('active', '=', True)])
con_code = activos.filtered(lambda p: (p.default_code or '').strip())
print('Total activos            : %s' % len(activos))
print('Activos con default_code : %s' % len(con_code))
print('Activos sin default_code : %s' % (len(activos) - len(con_code)))

cnt = Counter((p.default_code or '').strip().upper() for p in con_code)
dups = {k: v for k, v in cnt.items() if v > 1}
print('Duplicados default_code  : %s %s' % (len(dups), list(dups.items())[:10]))

lens = Counter(len((p.default_code or '').strip()) for p in con_code)
print('Distribución largo SKU   : %s' % dict(sorted(lens.items())))

comp = Counter(p.company_id.name if p.company_id else '<COMPARTIDO>' for p in activos)
print('Distribución company_id  : %s' % dict(comp))

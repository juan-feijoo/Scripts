# -*- coding: utf-8 -*-
"""Genera instalar_en_sh.sh (con saltos de línea LF) y calcula los MD5 esperados."""
import glob
import hashlib
import os
import sys

TASK = 'dim38_stock_inicial'
BASE = os.path.dirname(os.path.abspath(__file__))


def main():
    extra = sys.argv[1:]
    if extra:
        files = [f.replace('\\', '/') for f in extra]
        out_name = 'instalar_extra.sh'
    else:
        files = ['run_all.sh', 'scripts/_lib.py'] + sorted(
            f.replace('\\', '/') for f in glob.glob('scripts/[0-9]*.py', root_dir=BASE)
        )
        out_name = 'instalar_en_sh.sh'

    for rel in files:
        p = os.path.join(BASE, rel)
        with open(p, 'rb') as f:
            data = f.read().replace(b'\r\n', b'\n')
        if b'\n__EOF_AUDIT__\n' in data or data.startswith(b'__EOF_AUDIT__\n'):
            raise ValueError(f'{rel} contiene el delimitador __EOF_AUDIT__')
        with open(p, 'wb') as f:
            f.write(data)

    out_path = os.path.join(BASE, out_name)
    out_lines = [
        '#!/bin/bash',
        f'# Pegar completo en el shell de Odoo.sh. Crea/actualiza ~/tmp/{TASK}',
        f'mkdir -p ~/tmp/{TASK}/scripts && cd ~/tmp/{TASK}',
    ]
    for rel in files:
        out_lines.append(f"cat > ~/tmp/{TASK}/{rel} <<'__EOF_AUDIT__'")
        with open(os.path.join(BASE, rel), 'r', encoding='utf-8') as f:
            content = f.read()
        out_lines.append(content.rstrip('\n'))
        out_lines.append('__EOF_AUDIT__')

    out_lines.append(f'chmod +x ~/tmp/{TASK}/run_all.sh 2>/dev/null')
    out_lines.append(f"echo 'Instalado en ~/tmp/{TASK}:'; ls -R ~/tmp/{TASK} | head -50")

    final_bytes = ('\n'.join(out_lines) + '\n').encode('utf-8')
    with open(out_path, 'wb') as f:
        f.write(final_bytes)

    line_count = final_bytes.count(b'\n')
    print(f'OK -> {out_path} ({line_count} líneas)')
    print('\nVerificación en el sh:')
    print(f"  cd ~/tmp/{TASK} && sed -i 's/\\r$//' {' '.join(files)} && chmod +x run_all.sh && md5sum {' '.join(files)}")
    print('\nmd5 esperados:')
    for rel in files:
        with open(os.path.join(BASE, rel), 'rb') as f:
            digest = hashlib.md5(f.read()).hexdigest()
        print(f'  {digest}  {rel}')


if __name__ == '__main__':
    main()

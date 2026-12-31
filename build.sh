#!/bin/bash
# Packs the app into Fakeflix.wgt (unsigned: the installer signs it for your TV).
#   bash build.sh            for your own server, with local.env's addresses
#   bash build.sh --public   for anyone: the app asks for the server's address
# Only needed when config.xml, js/loader.js, fonts or images change. For anything else use publish.sh.
cd "$(dirname "$0")" && python3 bundle.py "$@" && python3 - <<'PY'
import zipfile,os
with zipfile.ZipFile('Fakeflix.wgt','w',zipfile.ZIP_DEFLATED) as z:
    for f in ['config.xml','index.html','icon.png','css/app.css','js/app.js']: z.write(f)
    z.write('build/loader.js','js/loader.js')
    for d in ['fonts','img']:
        for n in sorted(os.listdir(d)):
            if not n.startswith('.'): z.write(d+'/'+n)
print('Fakeflix.wgt', os.path.getsize('Fakeflix.wgt')//1024, 'KB')
PY

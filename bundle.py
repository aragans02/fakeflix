# Joins the source into js/app.js (goes in the package) and app.json (goes to atlas), with local.env's addresses filled in.
import json,os,re,sys
from settings import load,fill
ORDER='config core api cards profiles home browse details search player main'.split()
env=load()
html=open('index.html').read(); v=sys.argv[1] if len(sys.argv)>1 else re.search(r'data-version="([\d.]+)"',html)[1]
js=fill('\n'.join(open(f'js/{n}.js').read() for n in ORDER),env)
open('js/app.js','w').write(js)
os.makedirs('build',exist_ok=True); open('build/loader.js','w').write(fill(open('js/loader.js').read(),env))
css=open('css/app.css').read().replace('../fonts/','fonts/')
body=re.search(r'<div id="root">\n(.*)</div>\n<script src="js/loader',html,re.S)[1]
json.dump({'version':v,'shell':1,'css':css,'body':body,'js':js},open('app.json','w'))
print('version',v)

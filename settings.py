# Reads local.env, which holds this home's addresses and stays out of git. `python3 settings.py NAME` prints one value.
import os,re,sys
def load():
    p=os.path.join(os.path.dirname(os.path.abspath(__file__)),'local.env')
    if not os.path.exists(p):sys.exit('Copy local.env.example to local.env and fill it in first.')
    env=dict(l.strip().split('=',1) for l in open(p) if '=' in l and not l.startswith('#'))
    if env.get('HOMELAB'):env['HOMELAB']=os.path.expanduser(env['HOMELAB'])
    return env
def fill(text,env):
    def one(m):
        if not env.get(m[1]):sys.exit(m[1]+' is missing from local.env')
        return env[m[1]]
    return re.sub(r'__([A-Z]+(?:_[A-Z]+)*)__',one,text)
def blank(text):
    # The public build: no server, and nothing that names one.
    text=re.sub(r"\['http://__JELLYFIN_HOST__[^']*'\]","[]",text)
    text=re.sub(r"'(?:http://)?__JELLYFIN_[A-Z_]+__[^']*'","''",text)
    if re.search(r'__[A-Z]+(?:_[A-Z]+)*__',text):sys.exit('An address is still in the public build.')
    return text
if __name__=='__main__':print(fill('__%s__'%sys.argv[1],load()))

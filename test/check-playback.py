# Asks the live server how it would send every film and episode to the TV. Starts nothing.
import json,os,collections,urllib.request,concurrent.futures as cf
import sys;sys.path.insert(0,os.path.join(os.path.dirname(os.path.abspath(__file__)),'..'));from settings import load;HOME=load()
env=dict(l.split('=',1) for l in open(os.path.join(HOME['HOMELAB'],'services.env')).read().splitlines() if '=' in l and not l.startswith('#'));env={k:v.strip().strip('"\'') for k,v in env.items()}
J,K=env['JELLYFIN_URL'],env['JELLYFIN_KEY'];P=json.load(open('device-profile.json'))
def j(p,b=None):return json.loads(urllib.request.urlopen(urllib.request.Request(J+p,data=json.dumps(b).encode() if b else None,headers={'Authorization':'MediaBrowser Token="%s"'%K,'Content-Type':'application/json'}),timeout=90).read())
U=[u['Id'] for u in j('/Users') if u['Name']==HOME['JELLYFIN_USER']][0]
its=j('/Items?userId=%s&recursive=true&includeItemTypes=Movie,Episode&isMissing=false'%U)['Items']
def one(i):
    try:
        r=j('/Items/%s/PlaybackInfo?userId=%s'%(i['Id'],U),dict(UserId=U,DeviceProfile=P,MaxStreamingBitrate=120000000,EnableDirectPlay=True,EnableDirectStream=True,AutoOpenLiveStream=False))
        s=r['MediaSources'][0];return i,('direct' if s['SupportsDirectPlay'] else 'server: '+str(s.get('TranscodingUrl','').split('TranscodeReasons=')[-1][:80])),s
    except Exception as e:return i,'ERROR '+str(e),None
C=collections.Counter();ex={}
with cf.ThreadPoolExecutor(4) as x:
    for i,k,s in x.map(one,its):C[k]+=1;ex.setdefault(k,[]).append(i.get('SeriesName') or i['Name'])
    last=s
for k,v in C.most_common():print(v,k,'' if k=='direct' else sorted(set(ex[k]))[:6])

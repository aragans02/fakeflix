# Saves a read-only snapshot of the library so the TV app can be tested without a sign-in.
import json,re,os,urllib.request,urllib.parse
import sys;sys.path.insert(0,os.path.join(os.path.dirname(os.path.abspath(__file__)),'..'));from settings import load;HOME=load()
env=dict(l.split('=',1) for l in open(os.path.join(HOME['HOMELAB'],'services.env')).read().splitlines() if '=' in l and not l.startswith('#'))
env={k:v.strip().strip('"\'') for k,v in env.items()}
J,K=env['JELLYFIN_URL'],env['JELLYFIN_KEY']
def j(p,q=None,seerr=False):
    b,h=(env['SEERR_URL']+'/api/v1',{'X-Api-Key':env['SEERR_KEY']}) if seerr else (J,{'Authorization':'MediaBrowser Token="%s"'%K})
    u=b+p+('?'+urllib.parse.urlencode(q,quote_via=urllib.parse.quote) if q else '')
    r=urllib.request.urlopen(urllib.request.Request(u,headers=h),timeout=60).read()
    return json.loads(r) if r else None
U=[u['Id'] for u in j('/Users') if u['Name']==HOME['JELLYFIN_USER']][0]
o={}
o['items']=j('/Items',dict(userId=U,recursive='true',includeItemTypes='Movie,Series,BoxSet',fields='Overview,Genres,RemoteTrailers,DateCreated',imageTypeLimit=1))['Items']
o['resume']=j('/UserItems/Resume',dict(userId=U,mediaTypes='Video',limit=16))
o['nextup']=j('/Shows/NextUp',dict(userId=U,limit=16,enableResumable='false'))
o['bar']=j('/MediaBarEnhanced/Config'); o['genres']=j('/Genres',dict(userId=U,includeItemTypes='Movie',recursive='true'))
for k in('full','seasons','eps','similar','segs'):o[k]={}
pick=[i for i in o['items'] if i['Name'] in('The Bear','Ted Lasso','Harry Potter')]+[i for i in o['items'] if i['Type']=='Movie'][:6]
for i in pick+(o['resume']['Items']+o['nextup']['Items'])[:6]:
    d=i['Id'];o['full'][d]=j('/Items/'+d,dict(userId=U));o['similar'][d]=j('/Items/%s/Similar'%d,dict(userId=U,limit=14))
    if i['Type']=='Series':o['seasons'][d]=j('/Shows/%s/Seasons'%d,dict(userId=U));o['eps'][d]=j('/Shows/%s/Episodes'%d,dict(userId=U,fields='Overview'))
    if i['Type'] in('Movie','Episode'):o['segs'][d]=j('/MediaSegments/'+d)
o['trending']=j('/discover/trending',dict(page=1),True);o['search']=j('/search',dict(query='dune',page=1),True);o['tv']=j('/tv/136315',None,True)
o['tc']={k:v for k,v in j('/JellyfinEnhanced/tag-cache/'+U)['items'].items() if v['Type']!='Episode'}
o['uid']=U
s=re.sub(r'"Path":\s*"[^"]*"','"Path":""',json.dumps(o).replace(K,'X'))
open('fixtures.json','w').write(s);print(len(s),{k:len(v) for k,v in o.items()})

// Stand-in Jellyfin: real library data from fixtures.json, real artwork, nothing written back.
const http=require('http'),fs=require('fs'),path=require('path'),{execFile}=require('child_process');
const home=Object.fromEntries(fs.readFileSync(path.join(__dirname,'../local.env'),'utf8').split('\n').filter(l=>/^\w+=/.test(l)).map(l=>[l.slice(0,l.indexOf('=')),l.slice(l.indexOf('=')+1).trim()]));
const fx=JSON.parse(fs.readFileSync(process.env.FX||__dirname+'/fixtures.json')),APP=process.env.APP||path.join(__dirname,'..'),ART=home.ARTWORK_URL;
const log=[],by=Object.fromEntries(fx.items.map(i=>[i.Id,i]));const ty={js:'text/javascript',css:'text/css',html:'text/html',png:'image/png',woff2:'font/woff2'};
let qc=0,cache={};
http.createServer((q,s)=>{const u=new URL(q.url,'http://x'),p=u.pathname,g=k=>u.searchParams.get(k);let b='';q.on('data',d=>b+=d);q.on('end',()=>{
 const J=(o,c=200)=>{s.writeHead(c,{'Content-Type':'application/json'});s.end(JSON.stringify(o))};let m;
 if(p==='/log')return J(log);
 if(q.method!=='GET'||/Playing|stream\./.test(p))log.push([q.method,p,b.slice(0,9000)]);
 if(/Images\/|UserImage/.test(p)){const f='/tmp/art/'+Buffer.from(q.url).toString('base64url').slice(-180);const send=()=>{s.writeHead(200,{'Content-Type':'image/webp'});fs.createReadStream(f).pipe(s)};if(fs.existsSync(f))return send();fs.mkdirSync('/tmp/art',{recursive:true});return execFile('curl',['-s','-f','-m','25','-o',f+'.t',ART+q.url],e=>{if(e){s.writeHead(404);return s.end()}fs.renameSync(f+'.t',f);send()})}
 if(p==='/System/Info/Public')return J({Id:home.JELLYFIN_SERVER_ID});
 if(p==='/QuickConnect/Initiate')return qc=0,J({Code:'482913',Secret:'s'}); if(p==='/QuickConnect/Connect')return J({Authenticated:++qc>2});
 if(p==='/Users/AuthenticateWithQuickConnect')return J({User:{Id:fx.uid,Name:home.JELLYFIN_USER},AccessToken:'tok'});
 if(p==='/Users/Me')return J({Id:fx.uid,Name:home.JELLYFIN_USER});
 if(p==='/MediaBarEnhanced/Config')return J(fx.bar); if(p==='/Genres')return J(fx.genres);
 if(p==='/UserItems/Resume')return J(fx.resume); if(p==='/Shows/NextUp'){const id=g('seriesId');return J({Items:id?fx.nextup.Items.concat(fx.resume.Items).filter(i=>i.SeriesId===id):fx.nextup.Items})}
 if(p.startsWith('/JellyfinEnhanced/tag-cache'))return J({items:fx.tc});
 if(p.endsWith('/discover/trending'))return J(fx.trending); if(p.endsWith('/jellyseerr/search'))return J(fx.search);
 if(p.includes('/jellyseerr/tv/'))return J(fx.tv); if(p.endsWith('/jellyseerr/request'))return J({id:1});
 if(m=/^\/MediaSegments\/(\w+)/.exec(p))return J({Items:[{Type:'Intro',StartTicks:8e7,EndTicks:3e8},{Type:'Outro',StartTicks:7e8,EndTicks:9e8}]});
 if(m=/^\/Items\/(\w+)\/PlaybackInfo/.exec(p)){const f=fx.full[m[1]]||Object.values(fx.full).find(x=>x.MediaSources);const x=JSON.parse(JSON.stringify((f.MediaSources||[{MediaStreams:[],Id:m[1]}])[0]));x.RunTimeTicks=9e8;x.TranscodingUrl='/videos/x/stream.mkv?ApiKey=t';return J({PlaySessionId:'ps',MediaSources:[x]})}
 if(/\/stream\./.test(p)){const f=__dirname+'/t.mp4',n=fs.statSync(f).size,r=/bytes=(\d+)-(\d*)/.exec(q.headers.range||'');if(!r){s.writeHead(200,{'Content-Length':n,'Accept-Ranges':'bytes','Content-Type':'video/mp4'});return fs.createReadStream(f).pipe(s)}const a=+r[1],z=r[2]?+r[2]:n-1;s.writeHead(206,{'Content-Range':`bytes ${a}-${z}/${n}`,'Content-Length':z-a+1,'Content-Type':'video/mp4'});return fs.createReadStream(f,{start:a,end:z}).pipe(s)}
 if(/Subtitles\/.*Stream\.js/.test(p))return J({TrackEvents:Array.from({length:20},(_,k)=>({StartPositionTicks:k*5e7,EndPositionTicks:k*5e7+4e7,Text:'<i>Line '+k+'</i> of the test\\Nsecond line'}))});
 if(m=/^\/Items\/(\w+)\/Similar/.exec(p))return J(fx.similar[m[1]]||{Items:fx.items.slice(0,14)});
 if(m=/^\/Shows\/(\w+)\/Seasons/.exec(p))return J(fx.seasons[m[1]]||{Items:[]});
 if(m=/^\/Shows\/(\w+)\/Episodes/.exec(p)){let l=(fx.eps[m[1]]||{Items:[]}).Items;if(g('seasonId'))l=l.filter(e=>e.SeasonId===g('seasonId'));if(g('startItemId')){const k=l.findIndex(e=>e.Id===g('startItemId'));l=l.slice(k<0?0:k).slice(0,2)}return J({Items:l})}
 if(m=/^\/Items\/(\w+)$/.exec(p)){const f=fx.full[m[1]]||by[m[1]]||Object.values(fx.eps).flatMap(e=>e.Items).find(e=>e.Id===m[1]);if(f&&f.UserData)f.UserData.PlaybackPositionTicks=Math.min(f.UserData.PlaybackPositionTicks||0,33e7);return f?J(f):J({},404)}
 if(p==='/Items'){let l=fx.items.filter(i=>(g('includeItemTypes')||'').split(',').includes(i.Type));if(g('parentId'))l=fx.items.slice(0,9);if(g('personIds'))l=fx.items.filter(i=>i.Type==='Movie').slice(0,4);const t=g('searchTerm');if(t)l=l.filter(i=>i.Name.toLowerCase().includes(t.toLowerCase()));if(g('genres'))l=l.filter(i=>(i.Genres||[]).includes(g('genres')));if(g('filters')==='IsFavorite')l=l.filter(i=>i.UserData.IsFavorite);const k=(g('sortBy')||'').split(',')[0];if(k==='Random')l=[...l].reverse();if(k==='CommunityRating')l=[...l].sort((a,b)=>(b.CommunityRating||0)-(a.CommunityRating||0));const st=+g('startIndex')||0;return J({TotalRecordCount:l.length,Items:l.slice(st,st+(+g('limit')||1e3))})}
 if(q.method!=='GET'){s.writeHead(204);return s.end()}
 let f=path.join(APP,p==='/'?'index.html':p);if(!f.startsWith(APP)||!fs.existsSync(f)){s.writeHead(404);return s.end()}let d=fs.readFileSync(f);if(p==='/js/config.js')d=String(d).replace(/__(\w+?)__/g,(_,k)=>home[k]||_);if(p==='/js/config.js')d+="\nFF.SERVERS=['http://localhost:9000'];FF.TRAILER_PAGE='http://localhost:9000/none';";s.writeHead(200,{'Content-Type':ty[f.split('.').pop()]||'text/plain'});s.end(d)})}).listen(9000);

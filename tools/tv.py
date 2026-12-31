# Talks to the Fakeflix app on the TV through Samsung's developer-mode port: DevTools for that one app only.
import socket,struct,json,base64,os,re,sys
sys.path.insert(0,os.path.join(os.path.dirname(os.path.abspath(__file__)),'..'));from settings import load;HOME=load()
APP='FkflxTV001.Fakeflix'
class Sdb:
    def __init__(s):
        s.k=socket.create_connection((HOME['TV_HOST'],26101),6);s.k.settimeout(12);s.n=0
        s.tx('CNXN',0x01000000,4096,b'host::\0');s.rx()
    def tx(s,c,a,b,d=b''):
        c=c.encode();n=struct.unpack('<I',c)[0];s.k.sendall(struct.pack('<4sIIIII',c,a,b,len(d),sum(d)&0xffffffff,n^0xffffffff)+d)
    def ex(s,n):
        o=b''
        while len(o)<n:
            x=s.k.recv(n-len(o))
            if not x:raise EOFError('TV closed the link')
            o+=x
        return o
    def rx(s):
        c,a,b,l,_,_=struct.unpack('<4sIIIII',s.ex(24));return c.decode(),a,b,s.ex(l)
    def shell(s,cmd,t=12):
        s.n+=1;me=s.n;s.k.settimeout(t);s.tx('OPEN',me,0,cmd.encode()+b'\0');o=b''
        try:
            while True:
                c,a,b,d=s.rx()
                if b!=me:continue
                if c=='WRTE':o+=d;s.tx('OKAY',me,a)
                if c=='CLSE':break
        except socket.timeout:pass
        return o.decode('utf8','replace')
class Stream:
    def __init__(s,port):
        s.s=Sdb();s.s.tx('OPEN',9,0,b'tcp:%d\0'%port);c,a,b,d=s.s.rx()
        if c!='OKAY':raise RuntimeError('port refused '+c)
        s.r=a;s.buf=b''
    def pump(s):
        c,a,b,d=s.s.rx()
        if c=='WRTE':s.buf+=d;s.s.tx('OKAY',9,s.r)
        elif c=='CLSE':raise EOFError('stream closed')
        return c
    def send(s,d):
        for i in range(0,len(d),4000):
            s.s.tx('WRTE',9,s.r,d[i:i+4000])
            while s.pump()!='OKAY':pass
    def read(s,n):
        while len(s.buf)<n:s.pump()
        o,s.buf=s.buf[:n],s.buf[n:];return o
    def line(s):
        while b'\r\n\r\n' not in s.buf:s.pump()
        i=s.buf.index(b'\r\n\r\n')+4;return s.read(i)
class Page:
    def __init__(s,port):
        t=Stream(port);t.send(b'GET /json HTTP/1.1\r\nHost: localhost\r\n\r\n');h=t.line().decode();L=int(re.search(r'content-length:\s*(\d+)',h,re.I)[1]);j=json.loads(t.read(L));t.s.k.close();__import__('time').sleep(1)
        pg=[x for x in j if x.get('type')=='page'][0];path=re.sub(r'^ws://[^/]*','',pg['webSocketDebuggerUrl']);s.t=Stream(port);s.id=0;s.ev=[]
        s.t.send(('GET %s HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n'%(path,base64.b64encode(os.urandom(16)).decode())).encode())
        assert b'101' in s.t.line()[:20]
    def frame(s):
        o=b''
        while True:
            a,b=s.t.read(2);n=b&127
            if n==126:n=struct.unpack('>H',s.t.read(2))[0]
            elif n==127:n=struct.unpack('>Q',s.t.read(8))[0]
            o+=s.t.read(n)
            if a&128:return o.decode('utf8','replace')
    def call(s,m,**p):
        s.id+=1;d=json.dumps(dict(id=s.id,method=m,params=p)).encode();k=os.urandom(4);n=len(d)
        h=b'\x81'+(bytes([128|n]) if n<126 else bytes([254])+struct.pack('>H',n) if n<65536 else bytes([255])+struct.pack('>Q',n))
        s.t.send(h+k+bytes(c^k[i&3] for i,c in enumerate(d)))
        while True:
            r=json.loads(s.frame())
            if r.get('id')==s.id:return r.get('result',r)
            s.ev.append(r)
    def js(s,e):
        r=s.call('Runtime.evaluate',expression=e,awaitPromise=True,returnByValue=True);return r.get('result',{}).get('value',r.get('exceptionDetails',r))
def launch():
    o=Sdb().shell('shell:0 debug '+APP);m=re.search(r'port:\s*(\d+)',o);print(o.strip()[:300]);return int(m[1])

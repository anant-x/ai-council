"""Signed, versioned local distribution. macOS/Linux; no dependencies beyond OpenSSL."""
import base64, contextlib, fcntl, hashlib, json, os, re, shutil, subprocess, sys, tempfile, urllib.request, zipfile
from pathlib import Path
from urllib.parse import urlsplit
VERSION='4.1.0'
FILES=('bridge.py','index.html','update.py','README.md','Launch.command','test_bridge.py','test_v3.py','publish.py','release-workflow.yml')
MAX_ARCHIVE=20_000_000
BOOT='''#!/usr/bin/env python3
import os,runpy,sys
from pathlib import Path
root=Path(__file__).resolve().parent
os.environ.setdefault('AI_COUNCIL_HOME',str(root))
path=(root/'current'/'bridge.py').resolve()
sys.path.insert(0,str(path.parent))
if len(sys.argv)>1 and sys.argv[1]=='serve':
    try:
        import update
        if update.status(root)['auto']:
            result=update.update(root,if_configured=True)
            if result.get('status')=='installed':
                path=(root/'current'/'bridge.py').resolve()
                sys.path.insert(0,str(path.parent))
                sys.modules.pop('update',None)
    except Exception as e:
        print('Update check skipped: '+str(e),file=sys.stderr)
runpy.run_path(str(path),run_name='__main__')
'''
def ver(s):
    if not isinstance(s,str) or not re.fullmatch(r'\d{1,5}\.\d{1,5}\.\d{1,5}',s): raise ValueError('Expected numeric version X.Y.Z')
    return tuple(map(int,s.split('.')))
def read(p,default=None):
    try: return json.loads(p.read_text())
    except FileNotFoundError: return {} if default is None else default
def atomic(p, data, mode=0o600):
    p=Path(p); p.parent.mkdir(parents=True,exist_ok=True)
    fd,tmp=tempfile.mkstemp(dir=p.parent,prefix='.tmp-')
    try:
        with os.fdopen(fd,'wb') as f: f.write(data); f.flush(); os.fsync(f.fileno())
        os.chmod(tmp,mode); os.replace(tmp,p)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)
def write(p,d): atomic(p,json.dumps(d,indent=2).encode())
@contextlib.contextmanager
def locked(root):
    root.mkdir(parents=True,exist_ok=True,mode=0o700)
    with (root/'update.lock').open('a') as f:
        os.chmod(root/'update.lock',0o600); fcntl.flock(f,fcntl.LOCK_EX); yield

def current(root):
    p=root/'current'/'release.json'
    return read(p,{'version':'2.0.0' if (root/'bridge.py').exists() else '0.0.0'}).get('version','0.0.0')
def activate(root, target):
    root, target = root.resolve(), target.resolve()
    if not target.is_dir() or target.parent.resolve()!=(root/'releases').resolve(): raise ValueError('Invalid release directory')
    link=root/('current.tmp-'+str(os.getpid()))
    try:
        link.symlink_to(target.relative_to(root)); os.replace(link,root/'current')
    finally:
        if link.is_symlink(): link.unlink()
def record(root,event,**data):
    import time
    p=root/'update-history.json'; h=read(p,[]); h.append({'at':time.time(),'event':event,**data}); write(p,h[-100:])
def selftest(directory):
    # Smoke-test trusted/signed code before activation, isolated from live state.
    with tempfile.TemporaryDirectory() as t:
        env=dict(os.environ,AI_COUNCIL_HOME=t,PYTHONDONTWRITEBYTECODE='1')
        for k in list(env):
            if any(x in k.upper() for x in ('API_KEY','TOKEN','SECRET','PASSWORD')): env.pop(k,None)
        r=subprocess.run([sys.executable,str(directory/'bridge.py'),'status'],cwd=directory,env=env,capture_output=True,text=True,timeout=30)
        if r.returncode: raise RuntimeError('New release failed smoke test: '+r.stderr[-500:])
        if not isinstance(json.loads(r.stdout),list): raise RuntimeError('Invalid smoke test response')
def stage(root, source, version, digest):
    base=root/'releases'; base.mkdir(mode=0o700,exist_ok=True)
    target=base/(version+'-'+digest[:12]);
    if target.exists():
        # Reuse only after matching every expected file, not just the name.
        if any(not (target/f).is_file() or (target/f).read_bytes()!=(source/f).read_bytes() for f in FILES): raise RuntimeError('Existing release directory differs')
        return target
    with tempfile.TemporaryDirectory(dir=base,prefix='.stage-') as td:
        tmp=Path(td)/'app'; tmp.mkdir(mode=0o700)
        for f in FILES:
            if not (source/f).is_file(): raise ValueError('Missing release file: '+f)
            shutil.copyfile(source/f,tmp/f); (tmp/f).chmod(0o700 if f in ('bridge.py','Launch.command','publish.py') else 0o600)
        write(tmp/'release.json',{'version':version,'sha256':digest}); selftest(tmp); os.rename(tmp,target)
    return target

def install(root, source):
    """Explicit manual install, including v2 migration; no history/key changes."""
    with locked(root):
        old=current(root)
        if ver(old)>=ver(VERSION) and (root/'current').is_symlink(): return (root/'current').resolve()
        digest=hashlib.sha256(b''.join((source/f).read_bytes() for f in FILES)).hexdigest()
        t=stage(root,source,VERSION,digest)
        if not (root/'current').is_symlink() and (root/'bridge.py').exists():
            backup=root/'legacy-v2'; backup.mkdir(mode=0o700,exist_ok=True)
            for f in ('bridge.py','index.html'):
                if (root/f).exists() and not (backup/f).exists(): shutil.copyfile(root/f,backup/f); (backup/f).chmod(0o600)
        if (root/'current').is_symlink() and (root/'current').resolve()!=t.resolve(): write(root/'previous.json',{'target':str((root/'current').resolve())})
        activate(root,t); atomic(root/'bridge.py',BOOT.encode(),0o700)
        record(root,'manual_install',version=VERSION,previous=old)
        return t

def https(url):
    u=urlsplit(url)
    if u.scheme!='https' or not u.hostname or u.username or u.password: raise ValueError('Updates require HTTPS URLs without credentials')
    return url
class HTTPSOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,req,fp,code,msg,headers,newurl):
        https(newurl); return super().redirect_request(req,fp,code,msg,headers,newurl)
def fetch(url,limit):
    with urllib.request.build_opener(HTTPSOnly()).open(https(url),timeout=25) as r: data=r.read(limit+1)
    if len(data)>limit: raise ValueError('Update exceeds size limit')
    return data
def configure(root,feed,key,channel='stable',auto=True):
    https(feed)
    if channel not in ('stable','nightly'): raise ValueError('Invalid channel')
    key=Path(key).expanduser().read_bytes()
    if len(key)>20000 or b'PUBLIC KEY' not in key: raise ValueError('Expected PEM public key')
    with locked(root):
        atomic(root/'update-public.pem',key); write(root/'update-config.json',{'feed':feed,'channel':channel,'auto':bool(auto),'key_sha256':hashlib.sha256(key).hexdigest()}); record(root,'configured',channel=channel)
def status(root):
    cfg=read(root/'update-config.json'); return {'running_version':VERSION,'installed_version':current(root),'configured':bool(cfg.get('feed')),'channel':cfg.get('channel','stable'),'auto':cfg.get('auto',False),'feed':cfg.get('feed',''),'history':read(root/'update-history.json',[])[-20:][::-1]}
def verify_envelope(raw,key):
    d=json.loads(raw); body=base64.b64decode(d['payload'],validate=True); sig=base64.b64decode(d['signature'],validate=True)
    if len(body)>100000 or len(sig)>8192: raise ValueError('Invalid signature envelope size')
    with tempfile.TemporaryDirectory() as td:
        p=Path(td); (p/'payload').write_bytes(body); (p/'sig').write_bytes(sig); (p/'key').write_bytes(key)
        r=subprocess.run(['openssl','dgst','-sha256','-verify',str(p/'key'),'-signature',str(p/'sig'),str(p/'payload')],capture_output=True,timeout=10)
        if r.returncode: raise ValueError('Update signature verification failed')
    return json.loads(body)
def unpack(data,directory):
    import io,stat
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        names=set(); size=0
        for i in z.infolist():
            name=i.filename
            if name=='ai_council/' and i.is_dir(): continue
            if not name.startswith('ai_council/') or name[len('ai_council/'):] not in FILES or name in names or i.is_dir() or stat.S_ISLNK(i.external_attr>>16): raise ValueError('Unexpected archive entry: '+name)
            size+=i.file_size
            if size>MAX_ARCHIVE: raise ValueError('Expanded archive too large')
            names.add(name); (directory/name.split('/')[-1]).write_bytes(z.read(i))
        if names!={'ai_council/'+f for f in FILES}: raise ValueError('Incomplete release archive')
def update(root,check_only=False,if_configured=False):
    with locked(root):
        cfg=read(root/'update-config.json')
        if not cfg.get('feed'):
            if if_configured: return {'status':'not_configured'}
            raise ValueError('No signed update feed configured. See README.')
        key=(root/'update-public.pem').read_bytes()
        if hashlib.sha256(key).hexdigest()!=cfg['key_sha256']: raise ValueError('Pinned public key mismatch')
        m=verify_envelope(fetch(cfg['feed'],200000),key)
        version=m['version']; v=ver(version); old=current(root); high=read(root/'update-highwater.json').get(cfg['channel'],'0.0.0')
        if m.get('schema')!=1 or m.get('channel')!=cfg['channel']: raise ValueError('Wrong feed schema or channel')
        if v<ver(high): raise ValueError('Rejected older signed manifest')
        if v<=ver(old): return {'status':'current','version':old}
        if not isinstance(m.get('size'),int) or not 0<m['size']<=MAX_ARCHIVE or not re.fullmatch('[0-9a-f]{64}',m.get('sha256','')): raise ValueError('Invalid artifact metadata')
        if check_only: return {'status':'available','version':version,'current':old}
        data=fetch(m['url'],m['size']); digest=hashlib.sha256(data).hexdigest()
        if len(data)!=m['size'] or digest!=m['sha256']: raise ValueError('Artifact checksum or length mismatch')
        with tempfile.TemporaryDirectory() as td:
            p=Path(td); unpack(data,p)
            # Confirm source version agrees with signed manifest before smoke test.
            if not re.search(r"^VERSION\s*=\s*['\"]"+re.escape(version)+r"['\"]\s*$",(p/'update.py').read_text(),re.M): raise ValueError('Bundle version mismatch')
            target=stage(root,p,version,digest)
        if (root/'current').is_symlink(): write(root/'previous.json',{'target':str((root/'current').resolve())})
        activate(root,target); highwater=read(root/'update-highwater.json'); highwater[cfg['channel']]=version; write(root/'update-highwater.json',highwater); record(root,'activated',version=version,previous=old)
        return {'status':'installed','version':version,'restart_required':True}
def rollback(root):
    with locked(root):
        prev=Path(read(root/'previous.json').get('target','/invalid')); old=(root/'current').resolve()
        if not prev.is_dir() or prev==old or prev.parent.resolve()!=(root/'releases').resolve(): raise ValueError('No previous v3 release to roll back to')
        selftest(prev); activate(root,prev); cfg=read(root/'update-config.json');
        if cfg: cfg['auto']=False; write(root/'update-config.json',cfg)
        write(root/'previous.json',{'target':str(old)}); record(root,'rollback',version=current(root)); return {'status':'rolled_back','version':current(root),'restart_required':True}


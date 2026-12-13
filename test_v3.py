import base64,hashlib,io,json,os,shutil,subprocess,sys,tempfile,unittest,zipfile
from pathlib import Path
from unittest.mock import patch
import bridge as b
import update as u
class V3(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(); self.root=Path(self.tmp.name)/'home'; self.old=b.ROOT;b.ROOT=self.root;b.init();b.RUNS.clear();b.CANCEL.clear()
    def tearDown(self):b.ROOT=self.old;self.tmp.cleanup()
    def test_team_pipeline(self):
        t=b.team_save(dict(name='Research',agents=[{'provider':'demo-a','role':'Architect'},{'provider':'demo-b','role':'Critic'}],mode='pipeline',rounds=1,chair=0));self.assertEqual(b.team_get('Research'),t)
        seen=[]
        def fake(p,m,prompt,*a):
            seen.append(prompt);return {'text':'answer-'+p,'usage':{},'seconds':0,'model':'demo'}
        with patch.object(b,'call',side_effect=fake):r=b.get_run(b.start({**t,'task':'Design'},False))
        self.assertEqual(r['status'],'completed');self.assertEqual(len(seen),3);self.assertIn('answer-demo-a',seen[1]);self.assertEqual(b.metrics()['live_runs'],0);b.team_delete('Research');self.assertEqual(b.team_list(),[])
    def test_migrate_v2(self):
        (self.root/'bridge.py').write_text('old v2');(self.root/'index.html').write_text('old html');b.save_model('gemini','my-model');rid=b.start(dict(task='old history',agents=[{'provider':'demo-a'}]),False)
        t=u.install(self.root,b.HERE);self.assertTrue((self.root/'current').is_symlink());self.assertEqual(u.current(self.root),u.VERSION);self.assertEqual((self.root/'legacy-v2'/'bridge.py').read_text(),'old v2');self.assertEqual(b.config()['gemini'],'my-model');self.assertEqual(b.get_run(rid)['task'],'old history')
        out=subprocess.check_output([sys.executable,str(self.root/'bridge.py'),'version'],text=True,env=dict(os.environ,AI_COUNCIL_HOME=str(self.root)));self.assertEqual(out.strip(),u.VERSION)
    @unittest.skipUnless(shutil.which('openssl'),'openssl required')
    def test_signed_upgrade_and_rollback(self):
        u.install(self.root,b.HERE);p=Path(self.tmp.name);key=p/'private.pem';pub=p/'public.pem';subprocess.run(['openssl','genpkey','-algorithm','RSA','-pkeyopt','rsa_keygen_bits:2048','-out',str(key)],check=True,capture_output=True);subprocess.run(['openssl','pkey','-in',str(key),'-pubout','-out',str(pub)],check=True,capture_output=True)
        u.configure(self.root,'https://example.invalid/manifest',pub);archive=io.BytesIO(); major,minor,patchnum=u.ver(u.VERSION); next_version=f'{major}.{minor}.{patchnum+1}'
        with zipfile.ZipFile(archive,'w') as z:
            for f in u.FILES:
                data=(b.HERE/f).read_bytes()
                if f=='update.py': data=data.replace(f"VERSION='{u.VERSION}'".encode(),f"VERSION='{next_version}'".encode())
                z.writestr('ai_council/'+f,data)
        raw=archive.getvalue();body=json.dumps({'schema':1,'channel':'stable','version':next_version,'url':'https://example.invalid/app','size':len(raw),'sha256':hashlib.sha256(raw).hexdigest()}).encode();(p/'body').write_bytes(body);sig=subprocess.check_output(['openssl','dgst','-sha256','-sign',str(key),str(p/'body')]);env=json.dumps({'payload':base64.b64encode(body).decode(),'signature':base64.b64encode(sig).decode()}).encode()
        with patch.object(u,'fetch',side_effect=[env,raw+b'!']):
            with self.assertRaises(ValueError):u.update(self.root)
        self.assertEqual(u.current(self.root),u.VERSION)
        with patch.object(u,'fetch',side_effect=[env,raw]):self.assertEqual(u.update(self.root)['version'],next_version)
        self.assertEqual(u.current(self.root),next_version);self.assertEqual(u.rollback(self.root)['version'],u.VERSION)
        with self.assertRaises(ValueError):u.verify_envelope(json.dumps({'payload':base64.b64encode(body+b' ').decode(),'signature':base64.b64encode(sig).decode()}).encode(),pub.read_bytes())
    def test_activate_through_symlinked_home_parent(self):
        target = u.install(self.root, b.HERE).resolve()
        alias = Path(self.tmp.name) / 'alias'
        alias.symlink_to(self.root.parent.resolve(), target_is_directory=True)
        u.activate(alias / self.root.name, target)
        self.assertEqual((self.root / 'current').readlink(), Path('releases') / target.name)
        self.assertEqual((self.root / 'current').resolve(), target)

    def test_logged_peer_and_metrics(self):
        with patch.object(b,'call',return_value={'text':'answer','model':'mock','usage':{'total_tokens':12},'seconds':2}):
            self.assertEqual(b.logged_peer('openai','test','task')['text'],'answer')
        r=b.get_run(b.history()[0]['id']);self.assertEqual(r['status'],'completed');self.assertEqual(r['call_limit'],1);self.assertEqual(b.metrics()['providers'][0]['tokens'],12)
    def test_zip_path_rejection(self):
        a=io.BytesIO()
        with zipfile.ZipFile(a,'w') as z:z.writestr('ai_council/../../evil','bad')
        with self.assertRaises(ValueError):u.unpack(a.getvalue(),Path(self.tmp.name))
if __name__=='__main__':unittest.main()

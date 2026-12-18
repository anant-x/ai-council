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
    def test_structured_decision_and_reference_validation(self):
        seen=[]
        def fake(p,m,prompt,*a):
            seen.append(prompt)
            if 'PHASE: Final synthesis' not in prompt:
                text='Public answer '+p
            else:
                import re
                refs=re.findall(r'^SOURCE (R\d+) ',prompt,re.M)
                text=json.dumps({'recommendation':{'text':'Test this','refs':refs+['R9999']},'agreements':[{'text':'Agree','refs':refs}], 'disagreements':[{'text':'Unverified','refs':[refs[0],'R9999']}], 'next_steps':[], 'uncertainties':'A test.'})
            return {'text':text,'usage':{},'seconds':0,'model':'mock'}
        with patch.object(b,'call',side_effect=fake):
            r=b.get_run(b.start(dict(task='test',agents=[{'provider':'demo-a'},{'provider':'demo-b'}],mode='parallel'),False))
        reply=next(e for e in r['events'] if e.get('phase')=='Final synthesis' and e['kind']=='reply')
        d=reply['decision']; refs=d['recommendation']['refs']
        self.assertEqual(len(refs),2); self.assertNotIn('R9999',refs)
        for ref in refs: self.assertEqual(r['events'][int(ref[1:])-1]['kind'],'reply')
        self.assertTrue(d['agreements'][0]['cross_member_refs']);self.assertFalse(d['disagreements'][0]['cross_member_refs'])
        self.assertIn('## Recommendation',reply['text']); self.assertIn('R9999',reply['raw_text'])
    def test_decision_fallback(self):
        self.assertIsNone(b.parse_decision('Plain answer only',{'R2':0}))
        self.assertIsNone(b.parse_decision('{"recommendation":"broken"}',{'R2':0}))
        r=b.get_run(b.start(dict(task='demo',agents=[{'provider':'demo-a'},{'provider':'demo-b'}],mode='parallel'),False))
        reply=next(e for e in r['events'] if e.get('phase')=='Final synthesis' and e['kind']=='reply')
        self.assertTrue(reply['decision']['recommendation']['refs']);self.assertTrue(r['demo'])
    def test_retry_creates_new_session_without_overwriting_original(self):
        data=dict(task='demo retry',agents=[{'provider':'demo-a'}])
        first=b.start(data,False); old=b.get_run(first)
        second=b.retry_run(first,background=False)
        self.assertNotEqual(first,second); self.assertEqual(b.get_run(second)['retry_of'],first)
        self.assertEqual(b.get_run(first),old)
    def test_retry_requires_live_and_project_consent(self):
        with patch.object(b,'call',return_value={'text':'mock','usage':{},'seconds':0,'model':'mock'}):
            first=b.start(dict(task='live',agents=[{'provider':'openai','model':'mock'}],project=str(self.root),allow_project=True),False)
        with self.assertRaises(ValueError): b.retry_run(first,background=False)
        with self.assertRaises(ValueError): b.retry_run(first,consent=True,background=False)
        with patch.object(b,'call',return_value={'text':'mock','usage':{},'seconds':0,'model':'mock'}):
            second=b.retry_run(first,consent=True,allow_project=True,background=False)
        self.assertEqual(b.get_run(second)['retry_of'],first)
    def test_atomic_backup_preserves_data_without_keys(self):
        import sqlite3
        b.save_model('openai','model-id')
        rid=b.start(dict(task='preserve me',agents=[{'provider':'demo-a'}]),False)
        b.KEYS['openai']='test-session-key-not-persisted'
        try:
            self.assertEqual(b.backup_history('startup','4.1.0'),'History backup saved')
            target=self.root/'backups'/'4.1.0-startup'
            self.assertTrue((target/'history.db').exists())
            with sqlite3.connect(target/'history.db') as db:
                row=db.execute('SELECT payload FROM runs WHERE id=?',(rid,)).fetchone()
                self.assertIn('preserve me',row[0]); self.assertNotIn('test-session-key-not-persisted',row[0])
                self.assertEqual(db.execute('PRAGMA quick_check').fetchone()[0],'ok')
            self.assertEqual(json.loads((target/'models.json').read_text())['openai'],'model-id')
            self.assertEqual(b.backup_history('startup','4.1.0'),'Backup already exists for this version')
            self.assertEqual(b.backup_history('pre-update','4.1.0'),'History backup saved')
            self.assertEqual(len(list((self.root/'backups').glob('*/history.db'))),2)
        finally: b.KEYS.pop('openai',None)
    def test_zip_path_rejection(self):
        a=io.BytesIO()
        with zipfile.ZipFile(a,'w') as z:z.writestr('ai_council/../../evil','bad')
        with self.assertRaises(ValueError):u.unpack(a.getvalue(),Path(self.tmp.name))
if __name__=='__main__':unittest.main()


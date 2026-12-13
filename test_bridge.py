import os,tempfile,unittest,json,subprocess,sys,time,re,urllib.request,urllib.error,threading
from pathlib import Path
from unittest.mock import patch
import bridge as b
class Tests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(); self.old=b.ROOT; b.ROOT=Path(self.tmp.name); b.init(); b.RUNS.clear(); b.CANCEL.clear()
    def tearDown(self):
        b.ROOT=self.old; self.tmp.cleanup()
    def payload(self,**kw):
        return dict(task='Test task',agents=[{'provider':'demo-a'},{'provider':'demo-b'},{'provider':'demo-c'}],mode='debate',rounds=2,chair=2,**kw)
    def test_demo(self):
        i=b.start(self.payload(),False); r=b.get_run(i); self.assertEqual(r['status'],'completed'); self.assertEqual(len([e for e in r['events'] if e['kind']=='reply']),7); self.assertTrue(r['demo']); b.RUNS.clear(); self.assertEqual(b.get_run(i)['status'],'completed'); self.assertEqual(b.history()[0]['id'],i)
    def test_bad_input(self):
        for change in ({'rounds':4},{'agents':[{'provider':'demo-a'},{'provider':'openai','model':'test'}]},{'project':'/tmp'},{'agents':[]}):
            p=self.payload(); p.update(change)
            with self.assertRaises(ValueError): b.validate(p)
    def test_peer_context_and_partial(self):
        seen=[]
        def call(p,m,prompt,*args):
            seen.append((p,prompt));
            if p=='demo-b': raise RuntimeError('mock unavailable')
            return {'text':'answer-'+p,'model':'mock','usage':{},'seconds':0}
        with patch.object(b,'call',side_effect=call): i=b.start(self.payload(),False)
        r=b.get_run(i); self.assertEqual(r['status'],'partial'); self.assertTrue(any('answer-demo-a' in q for _,q in seen)); self.assertTrue(any(e['kind']=='error' for e in r['events']))
    def test_api_mapping(self):
        with patch.object(b,'request',return_value={'choices':[{'message':{'content':'hello'}}],'usage':{'total_tokens':10}}) as req:
            r=b.call('openai','example','q',1000); self.assertEqual(r['text'],'hello'); self.assertEqual(req.call_args.args[2]['max_completion_tokens'],1000)
        with patch.object(b,'request',return_value={'content':[{'type':'text','text':'answer'}],'usage':{'input_tokens':3}}) as req:
            self.assertEqual(b.call('anthropic','example','q',1000)['text'],'answer'); self.assertEqual(req.call_args.args[1],'/messages')
    def test_cancel(self):
        c=threading.Event(); c.set(); r=b.validate(self.payload()); r.update(id='cancel',created=time.time(),status='running',events=[]); b.execute(r,c); self.assertEqual(r['status'],'cancelled'); self.assertFalse(any(e['kind']=='call_started' for e in r['events']))
    def test_redaction(self):
        b.KEYS['openai']='abcdefg-test-key'; self.assertNotIn('abcdefg-test-key',b.scrub('key abcdefg-test-key')); b.KEYS.clear()
    def test_mcp(self):
        env=dict(os.environ,AI_COUNCIL_HOME=str(b.ROOT)); msgs=[{'jsonrpc':'2.0','id':1,'method':'initialize','params':{'protocolVersion':'2025-03-26'}},{'jsonrpc':'2.0','method':'notifications/initialized'},{'jsonrpc':'2.0','id':2,'method':'tools/list'},{'jsonrpc':'2.0','id':3,'method':'tools/call','params':{'name':'list_peers'}}]; p=subprocess.run([sys.executable,str(b.HERE/'bridge.py'),'mcp'],input='\n'.join(map(json.dumps,msgs)),text=True,capture_output=True,env=env,timeout=10); self.assertEqual(p.returncode,0); out=[json.loads(s) for s in p.stdout.splitlines()]; self.assertEqual(len(out),3); self.assertEqual(out[1]['result']['tools'][0]['name'],'ask_peer')
    def test_http(self):
        env=dict(os.environ,AI_COUNCIL_HOME=str(b.ROOT)); p=subprocess.Popen([sys.executable,str(b.HERE/'bridge.py'),'serve','--port','0','--no-open'],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,env=env)
        try:
            url=p.stdout.readline().split('AI Council: ')[1].strip(); html=urllib.request.urlopen(url,timeout=5).read().decode(); token=re.search(r"const token='([^']+)'",html)[1]
            with self.assertRaises(urllib.error.HTTPError) as e: urllib.request.urlopen(url+'api/providers',timeout=5)
            self.assertEqual(e.exception.code,403)
            def req(path,data=None,headers=None):
                h={'X-Council-Token':token,'Content-Type':'application/json',**(headers or {})}; return json.load(urllib.request.urlopen(urllib.request.Request(url+'api/'+path,data=json.dumps(data).encode() if data is not None else None,headers=h),timeout=5))
            self.assertEqual(len(req('providers')),18)
            self.assertEqual(req('teams'),[]); self.assertFalse(req('update-status')['configured']); self.assertEqual(req('metrics')['live_runs'],0)
            req('team-save',{'name':'Demo team',**self.payload()}); self.assertEqual(req('teams')[0]['name'],'Demo team'); req('team-delete',{'name':'Demo team'}); self.assertEqual(req('teams'),[])
            with self.assertRaises(urllib.error.HTTPError): req('providers',headers={'Origin':'https://example.com'})
            i=req('start',self.payload())['id']; deadline=time.monotonic()+8
            while time.monotonic()<deadline:
                r=req('run/'+i)
                if r['status']!='running': break
                time.sleep(.1)
            self.assertEqual(r['status'],'completed'); self.assertEqual(req('history')[0]['id'],i); req('delete',{'id':i}); self.assertEqual(req('history'),[])
        finally:
            p.terminate(); p.communicate(timeout=5)
if __name__=='__main__': unittest.main()

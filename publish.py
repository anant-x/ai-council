#!/usr/bin/env python3
"""Build a release and signed manifest. Run only on a trusted release machine."""
import argparse,base64,hashlib,json,subprocess,tempfile,zipfile,sys
from pathlib import Path
from update import VERSION,FILES,https

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--key',required=True);p.add_argument('--url',required=True,help='Final HTTPS URL of the uploaded ZIP');p.add_argument('--channel',choices=['stable','nightly'],default='stable');p.add_argument('--out',default='dist');a=p.parse_args();https(a.url)
    here=Path(__file__).resolve().parent;out=Path(a.out);out.mkdir(parents=True,exist_ok=True)
    subprocess.run([sys.executable,'-m','unittest','-q','test_bridge.py','test_v3.py'],cwd=here,check=True)
    dest=out/('AI_Council_'+VERSION+'.zip')
    with zipfile.ZipFile(dest,'w',zipfile.ZIP_DEFLATED) as z:
        for f in FILES:z.write(here/f,'ai_council/'+f)
    b=dest.read_bytes();payload=json.dumps({'schema':1,'channel':a.channel,'version':VERSION,'url':a.url,'size':len(b),'sha256':hashlib.sha256(b).hexdigest()},sort_keys=True,separators=(',',':')).encode()
    with tempfile.TemporaryDirectory() as t:
        path=Path(t)/'payload';path.write_bytes(payload);sig=subprocess.check_output(['openssl','dgst','-sha256','-sign',str(Path(a.key).expanduser().resolve()),str(path)])
    (out/'manifest.json').write_text(json.dumps({'payload':base64.b64encode(payload).decode(),'signature':base64.b64encode(sig).decode()},indent=2))
    print(dest); print(out/'manifest.json')
if __name__=='__main__':main()

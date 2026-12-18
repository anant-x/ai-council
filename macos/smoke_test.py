"""Test the actual packaged engine, including TLS assets and demo in isolated data."""
import json
import os
import re
import secrets
import urllib.error
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

with tempfile.TemporaryDirectory() as home:
    env = {**os.environ, "AI_COUNCIL_HOME": home}
    env.pop("AI_COUNCIL_DESKTOP_PARENT", None)
    health_key=secrets.token_urlsafe(32)
    env["AI_COUNCIL_DESKTOP_HEALTH_KEY"]=health_key
    p = subprocess.Popen([str(Path(sys.argv[1]).resolve()), "serve", "--port", "0", "--no-open", "--desktop"],
                         env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        from concurrent.futures import ThreadPoolExecutor
        with ThreadPoolExecutor(1) as pool:
            future = pool.submit(p.stdout.readline)
            try:
                line = future.result(timeout=25)
            except TimeoutError:
                p.terminate()
                raise
        assert line.startswith("AI Council: "), "Bundled engine never became ready"
        url = line.split("AI Council: ")[1].strip()
        html = urllib.request.urlopen(url, timeout=5).read().decode()
        token = re.search(r"const token='([^']+)'", html)[1]
        def call(path, data=None):
            request = urllib.request.Request(url+"api/"+path,
                data=None if data is None else json.dumps(data).encode(),
                headers={"X-Council-Token": token, "Content-Type": "application/json"})
            return json.load(urllib.request.urlopen(request, timeout=5))
        assert call("app")["desktop"] is True
        def native(path, post=False, key=health_key):
            return json.load(urllib.request.urlopen(urllib.request.Request(url+"native/"+path, data=b"" if post else None, headers={"X-Council-Health-Key":key}), timeout=18))
        try:
            native("health", key="wrong")
            raise AssertionError("Unauthenticated native health request succeeded")
        except urllib.error.HTTPError as e: assert e.code==403
        assert native("health")["version"]==call("app")["version"]
        assert native("health")["active"]==0
        assert len(call("providers")) >= 18
        i = call("start", {"task": "Packaged offline smoke test", "agents": [{"provider":"demo-a"},{"provider":"demo-b"},{"provider":"demo-c"}], "chair":2, "mode":"debate", "rounds":3})["id"]
        try:
            native("prepare-update", post=True)
            raise AssertionError("Update preparation allowed during active session")
        except urllib.error.HTTPError as e: assert e.code==409
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            r = call("run/"+i)
            if r["status"] != "running": break
            time.sleep(.15)
        assert r["status"] == "completed", r["status"]
        final = next(e for e in r["events"] if e.get("phase")=="Final synthesis" and e["kind"]=="reply")
        assert final.get("decision",{}).get("recommendation",{}).get("refs")
        assert native("prepare-update", post=True)["ready"]
        assert native("health")["draining"] and native("health")["active"]==0
        assert list(Path(home).glob("backups/*/history.db"))
        try:
            call("start", {"task":"must not start during update", "agents":[{"provider":"demo-a"}]})
            raise AssertionError("New run started after update preparation")
        except urllib.error.HTTPError as e: assert e.code==400
        print("Packaged desktop engine smoke test passed: health authentication, live-run deferral, backup and drain.")
    finally:
        if p.poll() is None: p.terminate()
        try: p.communicate(timeout=6)
        except subprocess.TimeoutExpired:
            p.kill(); p.communicate()

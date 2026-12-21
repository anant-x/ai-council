"""Set only authenticated Sparkle feed settings in a fresh application plist."""
import base64
import os
import plistlib
import sys
from pathlib import Path
path = Path(sys.argv[1])
info = plistlib.loads(path.read_bytes())
version = sys.argv[2]
info["CFBundleShortVersionString"] = version
info["CFBundleVersion"] = version
key = os.getenv("COUNCIL_SPARKLE_PUBLIC_KEY", "").strip()
if key:
    if len(base64.b64decode(key, validate=True)) != 32:
        raise ValueError("Invalid Sparkle public key; expected base64 Ed25519 public key")
    info.update({
        "SUFeedURL": "https://raw.githubusercontent.com/anant-x/ai-council/mac-updates/appcast.xml",
        "SUPublicEDKey": key,
        "SUEnableAutomaticChecks": True,
        "SUScheduledCheckInterval": 86400,
        "SUAutomaticallyUpdate": True,
        "SUAllowsAutomaticUpdates": True,
        "SUEnableSystemProfiling": False,
        "SURequireSignedFeed": True,
        "SUVerifyUpdateBeforeExtraction": True,
        "SURequireFeedBundleIdentifier": True,
        "SUAllowsPackageUpdates": False,
        "SUAllowsKeyRotationBeforeExtraction": False,
    })
else:
    print("No Mac signing public key configured; this preview cannot auto-update.")
path.write_bytes(plistlib.dumps(info, sort_keys=False))

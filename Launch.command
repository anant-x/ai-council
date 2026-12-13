#!/bin/bash
set -e
cd "$(dirname "$0")"
command -v python3 >/dev/null 2>&1 || { echo 'Python 3.9+ required'; exit 1; }
python3 bridge.py install
exec python3 "${AI_COUNCIL_HOME:-$HOME/.ai-council}/bridge.py" serve

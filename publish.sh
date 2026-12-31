#!/bin/bash
# Sends the current source to atlas. The TV runs it the next time the app opens. No reinstall.
# Usage: bash publish.sh 1.1.1     (the number must be higher than the last one)
set -e
cd "$(dirname "$0")"; HOST=$(python3 settings.py JELLYFIN_HOST); CT=$(python3 settings.py JELLYFIN_CT); HOMELAB=$(python3 settings.py HOMELAB); [ -n "$1" ] || { echo "Give a version, such as 1.1.1. Live now: $(curl -s -m 5 http://$HOST:8099/app.json | python3 -c 'import json,sys;print(json.load(sys.stdin)["version"])')"; exit 1; }
if command -v node >/dev/null; then for f in js/*.js; do node --check "$f"; done; fi
python3 bundle.py "$1"
(cd "$HOMELAB" && ./ssh.sh "cat > /tmp/ff-app.json && pct exec $CT -- bash -c 'cp -f /var/www/fakeflix-tv/app.json /var/www/fakeflix-tv/previous.json 2>/dev/null; true' && pct push $CT /tmp/ff-app.json /var/www/fakeflix-tv/app.new --perms 644 && pct exec $CT -- mv /var/www/fakeflix-tv/app.new /var/www/fakeflix-tv/app.json && rm /tmp/ff-app.json") < app.json
echo "Live now: $(curl -s -m 5 http://$HOST:8099/app.json | python3 -c 'import json,sys;print(json.load(sys.stdin)["version"])')"

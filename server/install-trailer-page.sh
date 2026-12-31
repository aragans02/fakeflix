#!/bin/bash
# Optional: adds trailer.html to the TV app's web folder (needs install-app-host.sh first). Undo with --remove.
set -e
cd "$(dirname "$0")/.."; HOST=$(python3 settings.py JELLYFIN_HOST); CT=$(python3 settings.py JELLYFIN_CT); PAGE=$PWD/server/trailer.html; cd "$(python3 settings.py HOMELAB)"
if [ "$1" = "--remove" ]; then ./ssh.sh "pct exec $CT -- rm -f /var/www/fakeflix-tv/trailer.html"; echo Removed.; exit 0; fi
./ssh.sh "cat > /tmp/ff-trailer.html && pct push $CT /tmp/ff-trailer.html /var/www/fakeflix-tv/trailer.html --perms 644 && rm /tmp/ff-trailer.html" < "$PAGE"
curl -s -o /dev/null -w 'Trailer page: HTTP %{http_code}\n' "http://$HOST:8099/trailer.html"

#!/bin/bash
# One-off: a home-network-only web folder in Jellyfin's container (nginx, port 8099) that the TV app loads its code from.
# Not reachable from outside (the away address only goes to port 8097). Undo with --remove.
set -e
cd "$(dirname "$0")/.."; CT=$(python3 settings.py JELLYFIN_CT); NET=$(python3 settings.py HOME_NETWORK); cd "$(python3 settings.py HOMELAB)"
if [ "$1" = "--remove" ]; then ./ssh.sh "pct exec $CT -- bash -c 'rm -f /etc/nginx/sites-enabled/fakeflix-tv && nginx -t && systemctl reload nginx'"; echo Removed.; exit 0; fi
sed "s#HOME_NETWORK#$NET#" <<'CONF' | ./ssh.sh "cat > /tmp/ff.conf && pct exec $CT -- mkdir -p /var/www/fakeflix-tv && pct push $CT /tmp/ff.conf /etc/nginx/sites-available/fakeflix-tv --perms 644 && rm /tmp/ff.conf"
log_format fakeflix_tv '$time_iso8601 $remote_addr $args';
server {
    listen 8099;
    allow HOME_NETWORK;
    deny all;
    root /var/www/fakeflix-tv;
    access_log off;
    add_header Access-Control-Allow-Origin * always;
    add_header Cache-Control "no-cache" always;
    gzip on;
    gzip_types application/json;
    location = /app.json { }
    location = /trailer.html { }
    location = /log { access_log /var/log/nginx/fakeflix-tv.log fakeflix_tv; return 204; }
    location / { return 404; }
}
CONF
./ssh.sh "pct exec $CT -- bash -c 'ln -sf ../sites-available/fakeflix-tv /etc/nginx/sites-enabled/fakeflix-tv; if nginx -t; then systemctl reload nginx; else rm /etc/nginx/sites-enabled/fakeflix-tv; exit 1; fi'"

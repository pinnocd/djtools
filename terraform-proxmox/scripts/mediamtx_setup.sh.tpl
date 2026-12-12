#!/usr/bin/env bash
# Rendered by Terraform. Installs MediaMTX ${version} as a systemd service.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl ca-certificates
# ffmpeg: TV re-encode; nginx: TV player page; python3-websockets: tvctl.
apt-get install -y -qq --no-install-recommends ffmpeg nginx python3-websockets

id mediamtx >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin mediamtx

tmp=$(mktemp -d)
curl -fsSL -o $tmp/mediamtx.tar.gz \
  https://github.com/bluenviron/mediamtx/releases/download/${version}/mediamtx_${version}_linux_amd64.tar.gz
tar -xzf $tmp/mediamtx.tar.gz -C $tmp
# Only restart (and drop live streams) when something actually changed.
changed=0
cmp -s $tmp/mediamtx /usr/local/bin/mediamtx || { install -m 755 $tmp/mediamtx /usr/local/bin/mediamtx; changed=1; }
# Keep an existing config so local edits survive upgrades.
mkdir -p /usr/local/etc
[ -f /usr/local/etc/mediamtx.yml ] || install -m 644 $tmp/mediamtx.yml /usr/local/etc/mediamtx.yml
rm -rf $tmp

unit_before=$(sha256sum /etc/systemd/system/mediamtx.service 2>/dev/null || true)
cat > /etc/systemd/system/mediamtx.service <<'UNIT'
[Unit]
Description=MediaMTX media server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=mediamtx
ExecStart=/usr/local/bin/mediamtx /usr/local/etc/mediamtx.yml
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT

[ "$unit_before" = "$(sha256sum /etc/systemd/system/mediamtx.service)" ] || changed=1

# Offer WebRTC only on the LAN NIC: TVs can't reach the internal 10.10.10.x
# address, and picking it left them buffering forever. mediamtx hot-reloads the
# file on any write, which drops WebRTC viewers, so only touch it when needed.
grep -q '^webrtcIPsFromInterfacesList: \[eth1\]' /usr/local/etc/mediamtx.yml ||
  sed -i 's/^webrtcIPsFromInterfacesList: .*/webrtcIPsFromInterfacesList: [eth1]/' /usr/local/etc/mediamtx.yml

# ── TV playback ───────────────────────────────────────────────────────────────
# LG TV browsers only play H.264 baseline without B-frames, and WebRTC has no AAC,
# so re-encode the OBS feed into a TV-friendly copy.
cat > /etc/systemd/system/sundayservice-tv.service <<'UNIT'
[Unit]
Description=Re-encode sundayservice for TV browsers (H.264 baseline, no B-frames, Opus) as sundayservice-tv
After=mediamtx.service
Requires=mediamtx.service

[Service]
# Retries every few seconds while the source is offline.
ExecStart=/usr/bin/ffmpeg -hide_banner -loglevel warning -rtsp_transport tcp -i rtsp://127.0.0.1:8554/sundayservice \
  -c:v libx264 -preset veryfast -tune zerolatency -profile:v baseline -pix_fmt yuv420p -g 30 -bf 0 \
  -b:v 3500k -maxrate 3500k -bufsize 1750k \
  -c:a libopus -b:a 128k -ar 48000 \
  -f rtsp -rtsp_transport tcp rtsp://127.0.0.1:8554/sundayservice-tv
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
UNIT

# Full-screen player page at http://<lan-ip>/tv/?s=<path>
mkdir -p /var/www/html/tv
echo '${player_html_b64}' | base64 -d > /var/www/html/tv/index.html

# tvctl: TV control. Pairing keys in /etc/tvctl/tvs.json are added by hand
# (each pairing needs someone to accept a prompt on the TV).
echo '${tvctl_b64}' | base64 -d > /usr/local/bin/tvctl
chmod 755 /usr/local/bin/tvctl
install -d -m 700 /etc/tvctl

# TV control page at http://<lan-ip>/tv/control/, backed by tv-control-api behind a PIN.
mkdir -p /var/www/html/tv/control
echo '${control_html_b64}' | base64 -d > /var/www/html/tv/control/index.html
echo '${control_api_b64}' | base64 -d > /usr/local/bin/tv-control-api
chmod 755 /usr/local/bin/tv-control-api
umask 077; echo '${tv_pin}' > /etc/tvctl/pin; umask 022

cat > /etc/systemd/system/tv-control.service <<'UNIT'
[Unit]
Description=TV control page backend
After=network-online.target

[Service]
ExecStart=/usr/local/bin/tv-control-api
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
UNIT

cat > /etc/nginx/sites-available/default <<'NGINX'
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    root /var/www/html;
    index index.html;

    location / {
        try_files $uri $uri/ =404;
    }

    # Start waits up to 90 s for TVs to come online.
    location /tv/control/api/ {
        proxy_pass http://127.0.0.1:8090/;
        proxy_read_timeout 180s;
    }
}
NGINX

cat > /etc/systemd/system/tv-keepawake.service <<'UNIT'
[Unit]
Description=Dismiss TV screen savers
ConditionPathExists=/etc/tvctl/tvs.json

[Service]
Type=oneshot
ExecStart=/usr/local/bin/tvctl keepawake
TimeoutStartSec=14
UNIT
cat > /etc/systemd/system/tv-keepawake.timer <<'UNIT'
[Unit]
Description=Check the TVs for screen savers every 15 seconds

[Timer]
OnBootSec=2min
OnUnitActiveSec=15s
AccuracySec=1s

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl enable mediamtx nginx sundayservice-tv tv-keepawake.timer tv-control
if [ $changed = 1 ] || ! systemctl is-active --quiet mediamtx; then systemctl restart mediamtx; sleep 2; fi
systemctl start nginx sundayservice-tv tv-keepawake.timer
systemctl restart tv-control
nginx -t -q && systemctl reload nginx
systemctl is-active mediamtx nginx sundayservice-tv tv-control
/usr/local/bin/mediamtx --version

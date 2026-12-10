#!/usr/bin/env bash
# Rendered by Terraform. Installs MediaMTX ${version} as a systemd service.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl ca-certificates

id mediamtx >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin mediamtx

tmp=$(mktemp -d)
curl -fsSL -o $tmp/mediamtx.tar.gz \
  https://github.com/bluenviron/mediamtx/releases/download/${version}/mediamtx_${version}_linux_amd64.tar.gz
tar -xzf $tmp/mediamtx.tar.gz -C $tmp
install -m 755 $tmp/mediamtx /usr/local/bin/mediamtx
# Keep an existing config so local edits survive upgrades.
mkdir -p /usr/local/etc
[ -f /usr/local/etc/mediamtx.yml ] || install -m 644 $tmp/mediamtx.yml /usr/local/etc/mediamtx.yml
rm -rf $tmp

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

systemctl daemon-reload
systemctl enable mediamtx
systemctl restart mediamtx
sleep 2
systemctl is-active mediamtx
/usr/local/bin/mediamtx --version

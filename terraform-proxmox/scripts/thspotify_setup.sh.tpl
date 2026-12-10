#!/usr/bin/env bash
# Rendered by Terraform. Installs raspotify (librespot) as Spotify Connect receiver "${device_name}".
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl ca-certificates gpg alsa-utils

install -d -m 755 /usr/share/keyrings
curl -fsSL https://dtcooper.github.io/raspotify/key.asc | gpg --dearmor --yes -o /usr/share/keyrings/raspotify.gpg
echo "deb [signed-by=/usr/share/keyrings/raspotify.gpg] https://dtcooper.github.io/raspotify raspotify main" \
  > /etc/apt/sources.list.d/raspotify.list
apt-get update -qq
apt-get install -y -qq -o Dpkg::Options::=--force-confold raspotify

# Set only the keys we own; leave the rest of the packaged config alone.
set_conf() {
  sed -i "/^#\?$1=/d" /etc/raspotify/conf
  echo "$1=\"$2\"" >> /etc/raspotify/conf
}
set_conf LIBRESPOT_NAME "${device_name}"
set_conf LIBRESPOT_DEVICE_TYPE "avr"
set_conf LIBRESPOT_BITRATE "320"

# The packaged unit doesn't restart, and librespot exits if played to with no
# sound card present — keep it coming back so it stays visible in Spotify.
mkdir -p /etc/systemd/system/raspotify.service.d
cat > /etc/systemd/system/raspotify.service.d/restart.conf <<'UNIT'
[Unit]
StartLimitIntervalSec=0

[Service]
Restart=always
RestartSec=5
UNIT

systemctl daemon-reload
systemctl enable raspotify
systemctl restart raspotify
sleep 2
systemctl is-active raspotify
# Lists the Behringer once it is plugged into the host.
aplay -l || echo "no sound card visible yet"

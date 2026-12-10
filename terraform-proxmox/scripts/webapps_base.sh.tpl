#!/usr/bin/env bash
# Rendered by Terraform. Base packages, per-hostname TLS certs and the
# catch-all nginx config for the webapps VM.
set -euo pipefail

cloud-init status --wait >/dev/null || true

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq nginx rsync ufw curl ca-certificates openssl

# ── Node.js 22 (same major as the Hostinger VPS) ──────────────────────────────
if ! command -v node >/dev/null 2>&1; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y -qq nodejs
fi
node -v

# ── Self-signed certs, one per hostname (kept across runs so browsers stay trusted)
mkdir -p /etc/ssl/private
for host in ${join(" ", cert_hosts)}; do
  if [ ! -f /etc/ssl/certs/$host.crt ]; then
    openssl req -x509 -nodes -days 3650 -newkey rsa:2048 -sha256 \
      -keyout /etc/ssl/private/$host.key -out /etc/ssl/certs/$host.crt \
      -subj "/CN=$host" -addext "subjectAltName=DNS:$host"
    chmod 600 /etc/ssl/private/$host.key
  fi
done

# ── nginx catch-all: HTTP → HTTPS, unknown hostnames dropped ─────────────────
rm -f /etc/nginx/sites-enabled/default
cat > /etc/nginx/sites-available/00-default <<'NGINX'
${default_site}
NGINX
ln -sf /etc/nginx/sites-available/00-default /etc/nginx/sites-enabled/00-default
systemctl enable nginx
nginx -t
systemctl reload nginx

# ── Firewall (APIs stay loopback-only behind nginx) ──────────────────────────
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp comment 'SSH'
ufw allow 80/tcp comment 'HTTP'
ufw allow 443/tcp comment 'HTTPS'
ufw --force enable

echo 'webapps base ready'

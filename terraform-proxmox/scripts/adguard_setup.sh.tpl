#!/usr/bin/env bash
# Rendered by Terraform. Installs AdGuard Home ${version}, completes the
# first-run wizard via its API and keeps the local DNS rewrites in sync.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl ca-certificates jq

# Port 53 must be free for AdGuard.
if systemctl is-active --quiet systemd-resolved; then
  mkdir -p /etc/systemd/resolved.conf.d
  printf '[Resolve]\nDNSStubListener=no\n' > /etc/systemd/resolved.conf.d/adguard.conf
  systemctl restart systemd-resolved
fi

# ── Install / upgrade binary ──────────────────────────────────────────────────
tmp=$(mktemp -d)
curl -fsSL -o $tmp/agh.tar.gz \
  https://github.com/AdguardTeam/AdGuardHome/releases/download/${version}/AdGuardHome_linux_amd64.tar.gz
tar -xzf $tmp/agh.tar.gz -C $tmp
mkdir -p /opt/AdGuardHome
if [ -x /opt/AdGuardHome/AdGuardHome ]; then
  systemctl stop AdGuardHome || true
  install -m 755 $tmp/AdGuardHome/AdGuardHome /opt/AdGuardHome/AdGuardHome
  systemctl start AdGuardHome
else
  install -m 755 $tmp/AdGuardHome/AdGuardHome /opt/AdGuardHome/AdGuardHome
  /opt/AdGuardHome/AdGuardHome -s install
fi
rm -rf $tmp

wait_for() {
  for _ in $(seq 1 30); do curl -fs -o /dev/null "$1" && return 0; sleep 1; done
  echo "timed out waiting for $1" >&2; return 1
}

# ── First-run wizard (only when no config exists yet) ─────────────────────────
if [ ! -f /opt/AdGuardHome/AdGuardHome.yaml ]; then
  wait_for http://127.0.0.1:3000/
  curl -fsS -X POST http://127.0.0.1:3000/control/install/configure \
    -H 'Content-Type: application/json' \
    -d @- <<'JSON'
{"web":{"ip":"0.0.0.0","port":80},"dns":{"ip":"0.0.0.0","port":53},"username":"${admin_user}","password":"${admin_password}"}
JSON
  sleep 3
fi

API=http://127.0.0.1/control
AUTH='${admin_user}:${admin_password}'
wait_for http://127.0.0.1/

# ── Upstream resolvers ────────────────────────────────────────────────────────
curl -fsS -u "$AUTH" -X POST $API/dns_config -H 'Content-Type: application/json' \
  -d '{"upstream_dns":${jsonencode(upstreams)}}'

# ── Local DNS rewrites ────────────────────────────────────────────────────────
existing=$(curl -fsS -u "$AUTH" $API/rewrite/list)
add_rewrite() {
  local domain=$1 answer=$2
  current=$(echo "$existing" | jq -r --arg d "$domain" '.[] | select(.domain == $d) | .answer')
  [ "$current" = "$answer" ] && return 0
  if [ -n "$current" ]; then
    curl -fsS -u "$AUTH" -X POST $API/rewrite/delete -H 'Content-Type: application/json' \
      -d "{\"domain\":\"$domain\",\"answer\":\"$current\"}"
  fi
  curl -fsS -u "$AUTH" -X POST $API/rewrite/add -H 'Content-Type: application/json' \
    -d "{\"domain\":\"$domain\",\"answer\":\"$answer\"}"
  echo "rewrite $domain -> $answer"
}
%{ for domain, answer in rewrites ~}
add_rewrite ${domain} ${answer}
%{ endfor ~}

systemctl is-active AdGuardHome
echo 'AdGuard Home ready'

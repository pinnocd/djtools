#!/usr/bin/env bash
# Rendered by Terraform. Installs PostgreSQL, opens it to the webapps VM only,
# and creates (or re-passwords) one database + login role per app.
set -euo pipefail

cloud-init status --wait >/dev/null || true

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq postgresql ufw
systemctl enable --now postgresql

PGVER=$(ls /etc/postgresql | sort -V | tail -1)
PGDIR=/etc/postgresql/$PGVER/main
echo "PostgreSQL $PGVER at $PGDIR"

# ── Listen on loopback + LAN address (SSL stays on: spacebooker requires it) ──
cat > $PGDIR/conf.d/90-terraform.conf <<'CONF'
listen_addresses = 'localhost,${postgres_ip}'
CONF

# ── pg_hba: managed block, one line per app, webapps VM only ──────────────────
sed -i '/# BEGIN terraform/,/# END terraform/d' $PGDIR/pg_hba.conf
{
  echo '# BEGIN terraform'
%{ for db, d in databases ~}
  echo 'host ${db} ${d.user} ${webapps_ip}/32 scram-sha-256'
%{ endfor ~}
  echo '# END terraform'
} >> $PGDIR/pg_hba.conf

# ── Roles + databases ─────────────────────────────────────────────────────────
sudo -u postgres psql -v ON_ERROR_STOP=1 -q <<'SQL'
%{ for db, d in databases ~}
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '${d.user}') THEN
    CREATE ROLE ${d.user} LOGIN PASSWORD '${d.password}';
  ELSE
    ALTER ROLE ${d.user} WITH LOGIN PASSWORD '${d.password}';
  END IF;
END $$;
SELECT 'CREATE DATABASE ${db} OWNER ${d.user}'
  WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = '${db}') \gexec
GRANT ALL PRIVILEGES ON DATABASE ${db} TO ${d.user};
\c ${db}
GRANT ALL ON SCHEMA public TO ${d.user};
\c postgres
%{ endfor ~}
SQL

systemctl restart postgresql
systemctl is-active postgresql

# ── Firewall ──────────────────────────────────────────────────────────────────
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp comment 'SSH'
ufw allow from ${webapps_ip} to any port 5432 proto tcp comment 'Postgres (webapps)'
ufw --force enable

echo 'PostgreSQL setup complete'

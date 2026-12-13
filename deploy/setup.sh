#!/usr/bin/env bash
# Sets up the API on a fresh Ubuntu 24.04 Lightsail instance. Run as the "ubuntu" user. Safe to re-run.
set -euo pipefail

REPO=https://github.com/MdMirzaShihab/FrenchCertBackendSimplified.git
DOMAIN=api.frenchcert.org
APP_DIR=/srv/frenchcert-api
ENV_FILE=/etc/frenchcert-api.env
export DEBIAN_FRONTEND=noninteractive

# Ask first, so the rest runs unattended
if ! sudo test -s "$ENV_FILE"; then
  echo "Copy both values from Render -> service -> Environment. Input is hidden."
  read -rsp "MONGO_URI: " MONGO_URI; echo
  read -rsp "JWT_SECRET: " JWT_SECRET; echo
  [[ $MONGO_URI == mongodb* && -n $JWT_SECRET ]] || { echo "MONGO_URI must start with mongodb, and JWT_SECRET must not be empty."; exit 1; }
  sudo install -m 600 /dev/null "$ENV_FILE"
  printf 'NODE_ENV=production\nPORT=5000\nMONGO_URI=%s\nJWT_SECRET=%s\n' "$MONGO_URI" "$JWT_SECRET" | sudo tee "$ENV_FILE" >/dev/null
fi

# apt and npm can run out of memory on 512 MB without swap
if [[ ! -f /swapfile ]]; then
  sudo fallocate -l 1G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile
  sudo swapon /swapfile
  echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
fi

# A fresh instance runs its own apt jobs at first boot; wait for them instead of failing on the lock
sudo cloud-init status --wait >/dev/null || true
echo 'DPkg::Lock::Timeout "300";' | sudo tee /etc/apt/apt.conf.d/99lock-timeout >/dev/null

sudo apt-get update
sudo -E apt-get install -y git curl gnupg debian-keyring debian-archive-keyring apt-transport-https

# Node 24, not newer: jsonwebtoken's dependencies crash on Node 25+
curl -fsSL https://deb.nodesource.com/setup_24.x | sudo -E bash -
curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/gpg.key | sudo gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt | sudo tee /etc/apt/sources.list.d/caddy-stable.list >/dev/null
sudo chmod o+r /usr/share/keyrings/caddy-stable-archive-keyring.gpg /etc/apt/sources.list.d/caddy-stable.list
sudo apt-get update
sudo -E apt-get install -y nodejs caddy

if [[ -d $APP_DIR/.git ]]; then
  git -C "$APP_DIR" pull --ff-only
else
  sudo install -d -o "$USER" "$APP_DIR"
  git clone "$REPO" "$APP_DIR"
fi
(cd "$APP_DIR" && npm ci --omit=dev)

sudo tee /etc/systemd/system/frenchcert-api.service >/dev/null <<UNIT
[Unit]
Description=FrenchCert API
After=network-online.target
Wants=network-online.target

[Service]
WorkingDirectory=$APP_DIR
EnvironmentFile=$ENV_FILE
ExecStart=/usr/bin/node src/server.js
Restart=always
RestartSec=5
DynamicUser=yes

[Install]
WantedBy=multi-user.target
UNIT
sudo systemctl daemon-reload
sudo systemctl enable frenchcert-api
sudo systemctl restart frenchcert-api

# Not reloaded here: Caddy can only get a certificate once DNS points at this server
sudo tee /etc/caddy/Caddyfile >/dev/null <<CADDY
$DOMAIN {
	encode gzip
	reverse_proxy localhost:5000
}
CADDY

if curl -fsS --retry 5 --retry-delay 3 --retry-all-errors --max-time 15 -o /dev/null http://localhost:5000/api/fields; then
  echo "OK: the API is running and can read MongoDB."
  echo "Next: point $DOMAIN at this server in Cloudflare, then run: sudo systemctl reload caddy"
else
  echo "FAILED: the API cannot read MongoDB. Is this server's static IP allowed in Atlas -> Network Access?"
  sudo journalctl -u frenchcert-api -n 20 --no-pager
  exit 1
fi

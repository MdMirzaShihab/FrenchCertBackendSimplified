#!/usr/bin/env bash
# Installs and restarts the code already pulled into this checkout. GitHub Actions runs it after each push to main.
set -euo pipefail
cd "$(dirname "$0")/.."

npm ci --omit=dev
sudo systemctl restart frenchcert-api

if ! curl -fsS --retry 5 --retry-delay 3 --retry-all-errors --max-time 15 -o /dev/null http://localhost:5000/api/fields; then
  # Logs stay on the server: the repo is public, so its Actions output is too
  echo "FAILED: the API is not healthy. On the server, run: sudo journalctl -u frenchcert-api -n 50"
  exit 1
fi
echo "Deployed $(git rev-parse --short HEAD)"

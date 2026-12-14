# FrenchCert Deployment

| Part | Repo | Host | URL |
|---|---|---|---|
| Backend (this repo) | `FrenchCertBackendSimplified` (`main`) | AWS Lightsail, $5 plan (Ubuntu 24.04) | https://api.frenchcert.org |
| Public site | `FrenchCertStaticFrontend` (`master`) | Cloudflare Pages | https://frenchcert.org |
| Admin panel | `FrenchcertFrontend` (`master`) | Cloudflare Pages | https://admin.frenchcert.org |

Database: MongoDB Atlas (cluster `9evw8pk`, database `FrenchCertv1`).

## Backend on AWS Lightsail

Caddy terminates HTTPS on the instance and forwards to the Node app, which systemd keeps running. Both frontends call `https://api.frenchcert.org`, so moving hosts only means changing that DNS record.

Render stays live until the last step. Both servers use the same database and the same `JWT_SECRET`, so nobody is logged out and no data is copied.

### 1. Create the instance

[Lightsail](https://lightsail.aws.amazon.com/) → **Create instance**

| Field | Value |
|---|---|
| Region | The AWS region closest to the Atlas cluster (Atlas → Database shows its region) |
| Platform / blueprint | Linux/Unix → **OS Only** → **Ubuntu 24.04 LTS** |
| Network type | **Dual-stack** (the IPv6-only plans cannot serve IPv4 visitors) |
| Plan | **$5/month** (512 MB RAM, 2 vCPU, 20 GB SSD) |
| Name | `frenchcert-api` |

Then open the instance → **Networking**:

1. **Attach static IP**. Without one, the address changes when the instance is stopped and started.
2. **IPv4 Firewall → Add rule → HTTPS (443)**. SSH (22) and HTTP (80) are already open, and Caddy needs both 80 and 443. Do not open 5000.

### 2. Allow the server in Atlas

Atlas → Security → **Network Access → Add IP Address** → the static IP.

### 3. Install the API

Open the instance → **Connect using SSH**, then run:

```
curl -fsSLO https://raw.githubusercontent.com/MdMirzaShihab/FrenchCertBackendSimplified/main/deploy/setup.sh
bash setup.sh
```

It asks for `MONGO_URI` and `JWT_SECRET`. Copy both, unchanged, from Render → service → **Environment**. They are stored only in `/etc/frenchcert-api.env`, readable by root.

When it prints `OK`, check that the new server returns the same data as the live one:

```
diff <(curl -s localhost:5000/api/fields) <(curl -s https://api.frenchcert.org/api/fields) && echo SAME
```

### 4. Switch DNS

1. Cloudflare → frenchcert.org → **DNS**: delete the `api` CNAME (it points to `frenchcertbackendsimplified.onrender.com`) and add type `A`, name `api`, the static IP, **DNS only (grey cloud)**.
2. On the server, straight away: `sudo systemctl reload caddy`. Caddy then requests the certificate and renews it automatically.

**To roll back:** delete the `A` record and restore the CNAME.

### 5. Test

- `https://api.frenchcert.org/` shows `FrenchCert Backend Running`
- `curl -sI https://api.frenchcert.org/ | grep -i render` prints nothing (DNS can take about 5 minutes)
- `curl -X POST https://api.frenchcert.org/api/fields` returns `401`
- https://frenchcert.org loads its content, and login works on https://admin.frenchcert.org
- Lightsail → **Reboot**: the API comes back without help

### 6. Retire Render

After a few days without problems, suspend and then delete the Render service. Then remove `0.0.0.0/0` and any Render addresses from Atlas → Network Access, keeping the static IP and your own machine's address.

### Updating the backend later

Pushing to `main` deploys automatically: `.github/workflows/deploy.yml` connects over SSH, pulls `main` and runs `deploy/deploy.sh`. The result is in the repo's **Actions** tab, where **Run workflow** deploys again without a push.

The workflow uses the `DEPLOY_SSH_KEY` repository secret. The matching line in `~/.ssh/authorized_keys` on the server limits that key to this one command. If the server or its static IP is replaced, update the address and host key in the workflow and add the key line to the new server.

To deploy by hand, run this on the server:

```
cd /srv/frenchcert-api && git pull --ff-only && bash deploy/deploy.sh
```

### Troubleshooting

| Symptom | Fix |
|---|---|
| API logs | `sudo journalctl -u frenchcert-api -n 50` |
| HTTPS or certificate errors | `sudo journalctl -u caddy -n 50`; check that 443 is open and `api` resolves to the static IP, then `sudo systemctl restart caddy` |
| `MongoDB connection error`, service keeps restarting | Static IP missing from Atlas Network Access |
| 502 from Caddy | The API is down; read its log |
| `Cannot read properties of undefined (reading 'prototype')` at startup | Node 25 or newer; use Node 24 |
| Change an environment variable | `sudo nano /etc/frenchcert-api.env`, then `sudo systemctl restart frenchcert-api` |

---

## Frontends on Cloudflare Pages

Do this once the backend test above passes. If the public repo is already connected to Cloudflare Pages, it may have auto-deployed after the last push. Check **Deployments**, and roll back if needed until the API is live.

Cloudflare → **Workers & Pages → Create → Pages → Connect to Git**

| Setting | Public site | Admin panel |
|---|---|---|
| Repo / branch | `FrenchCertStaticFrontend` / `master` | `FrenchcertFrontend` / `master` |
| Build command | `npm run build` | `npm run build` |
| Output directory | `dist` | `dist` |
| Env var | `NODE_VERSION=20` | `NODE_VERSION=20` |
| Custom domain | `frenchcert.org` (+ `www.frenchcert.org`) | `admin.frenchcert.org` |

- `VITE_API_URL=https://api.frenchcert.org` is already committed in each repo's `.env.production`. Override it in Cloudflare env vars only if the API moves.
- `public/_redirects` is already in both repos, so deep links like `/certifications` work.
- `frenchcert.org` is currently served from somewhere. Attach the custom domain only after the Pages build works. Leave cPanel's `/public_html` alone until the new site is live.

## Admin accounts

From any machine with this repo, `npm ci`, and a `.env` containing `MONGO_URI`:

```
npm run create-admin -- admin@frenchcert.org 'new-strong-password'
```

This creates the admin, or resets the password if the account exists. All create/edit/delete API calls need an admin login; reads and `/api/auth/login` are public.

## Local development

Port 5000 is taken by macOS AirPlay Receiver, so the backend runs on 5001 locally (both frontends' `.env.development` expect that):

```
# backend
PORT=5001 npm run dev
# public site (FrenchCertStaticFrontend)
npx vite --port 5173
# admin panel (FrenchcertFrontend)
npx vite --port 5174
```

The local `.env` points at the **live** Atlas database, so admin edits made locally are real.

# Horilla — Enfono test deploy runbook

Reproducible Docker deployment of Horilla (standalone Django HRMS, **not** Frappe) for a
throwaway/test server. Captures the setup first run by hand on `207.180.209.80`.

This `enfono-deploy` branch adds, on top of upstream `1.0`:

| File | Purpose |
|------|---------|
| `docker-compose.override.yml` | publishes web on `WEB_PORT` only, hides postgres, injects config from `.env` at runtime |
| `.env.prod.example` | hardened config template (copy → `.env`) |
| `entrypoint.sh` | admin creds now env-driven (was hardcoded `admin/admin`) |
| `.dockerignore` | excludes `.env*` so secrets never bake into the image |

Two containers come up: `server` (gunicorn) + `db` (postgres 16, internal only).

---

## 1. Prerequisites (on the test server)

```bash
# Docker engine + compose plugin
curl -fsSL https://get.docker.com | sh
systemctl enable --now docker
docker compose version    # must support the !override / !reset tags (v2.20+/v5+)
```

## 2. Clone + configure

```bash
cd /opt
git clone -b enfono-deploy https://github.com/sayanthns/horilla-hr.git horilla
cd horilla

cp .env.prod.example .env
# generate secrets:
python3 -c "import secrets; print('SECRET_KEY   =', secrets.token_urlsafe(50))"
python3 -c "import secrets; print('ADMIN_PASSWORD=', secrets.token_urlsafe(12))"
$EDITOR .env        # set SECRET_KEY, ALLOWED_HOSTS, CSRF_TRUSTED_ORIGINS,
                    # POSTGRES_PASSWORD, ADMIN_PASSWORD, WEB_PORT
chmod 600 .env
```

`ALLOWED_HOSTS` is the real guard on the published port: any request whose `Host`
header isn't listed gets HTTP 400, so even though `WEB_PORT` is open, only the intended
hostname is served (direct-IP probes are rejected).

## 3. Bring it up

```bash
docker compose up -d --build       # first build pulls heavy wheels (pandas/numpy/PyMuPDF), a few min
docker compose ps
docker compose logs -f server      # wait for: "Listening at: http://0.0.0.0:8000"
```

First boot runs migrate + collectstatic (~5k files) + creates the admin user, then gunicorn.

## 4. Verify locally

```bash
# correct host -> 200
curl -s -o /dev/null -w "%{http_code}\n" -H "Host: <ALLOWED_HOST>" http://127.0.0.1:${WEB_PORT:-8080}/login/
# wrong/no host -> 400 (ALLOWED_HOSTS guard)
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:${WEB_PORT:-8080}/
```

The app honours `X-Forwarded-Proto`, so behind a TLS-terminating proxy there is no
redirect loop (the proxy must set that header — Caddy and standard nginx configs do).

## 5. Expose with HTTPS

### Option A — gateway Caddy reverse-proxy (what the 207 test used)
On the Caddy gateway (Enfono control `194.163.160.83`):

1. DNS: create a **grey / DNS-only** A record `horilla.<domain>` → gateway IP
   (a Cloudflare-proxied record breaks ACME HTTP-01; a covering `*.<domain>` wildcard cert also works).
2. Append to `/etc/caddy/Caddyfile`:
   ```
   horilla.<domain> {
       reverse_proxy <TEST_SERVER_IP>:<WEB_PORT>
   }
   ```
3. `systemctl reload caddy`

Caddy sets `X-Forwarded-Proto: https` automatically and provisions the cert.

### Option B — TLS on the box itself
Run Caddy/nginx + certbot locally, reverse-proxy to `127.0.0.1:${WEB_PORT}`, and make
sure it forwards `X-Forwarded-Proto`. Only viable if the box owns ports 80/443.

## 6. Day-2

```bash
docker compose restart server      # restart app
docker compose logs --tail=100 server
docker compose down                # stop (keeps the db volume)
docker compose down -v             # stop + WIPE the database volume
git pull && docker compose up -d --build   # update to latest enfono-deploy
```

## 7. Teardown (when the test server is decommissioned)

Data dies with the box. Remove the external bits on the gateway:
- delete the `horilla.<domain>` block from the Caddyfile → `systemctl reload caddy`
- delete the `horilla.<domain>` DNS record

---

**Notes**
- Postgres uses the compose default user/db (`postgres`/`horilla`); the port is not
  published, so it's reachable only from the `server` container on the compose network.
- To rebase onto a newer upstream Horilla: `git fetch upstream && git rebase upstream/1.0`.

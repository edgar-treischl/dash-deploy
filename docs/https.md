# HTTPS: first setup, renewal, and rebuilding a VM

This guide recreates the setup for `dash.edgar-treischl.de` on a fresh Linux VM.
Commands assume Bash, root access, and a checkout at `/root/dash-deploy`.
The application files required by the image build must be present in
`deployments/{shell,class,academy,zhv}/current/`.

## How it works

- **First certificate:** Certbot temporarily serves its own HTTP server on port
  80 using `--standalone`. Nginx stays stopped because it cannot start without
  valid certificate files.
- **Normal operation:** Nginx serves HTTPS on port 443 and redirects HTTP to
  HTTPS, except for `/healthz` and `/.well-known/acme-challenge/`.
- **Renewal:** Certbot writes validation files into `./certbot-webroot`. Nginx
  serves that same directory on port 80. The renewal script reloads Nginx after
  a successful renewal check, without stopping it.
- **Certificate storage:** The complete `./certs` directory is mounted at
  `/etc/letsencrypt`. Mounting only `certs/live/` breaks the relative symlinks
  from `live/` into `archive/`.
- **Healthcheck:** Docker checks `http://127.0.0.1/healthz`, without depending on
  public DNS, HTTPS redirects, or IPv6 localhost.

There is deliberately no Nginx dependency on Certbot completing. The original
dependency caused a startup deadlock: webroot validation needed Nginx, but Nginx
waited for validation.

**`docker compose up certbot` is not a first-install command.** It uses webroot
validation and requires Nginx to be running with an existing certificate.

## 1. Prepare the replacement VM

Install Docker Engine with the Compose plugin, Git, curl, and cron. Ensure Docker
starts at boot. Check:

```bash
docker version
docker compose version
```

Before requesting a certificate:

- Point the domain's DNS `A` record to this VM's public IPv4 address.
- If an `AAAA` record exists, it must also reach this VM. The current Nginx
  configuration only declares IPv4 listeners; do not publish an unusable IPv6
  address.
- Allow incoming TCP ports **80 and 443** in both the cloud and VM firewalls.
- Ensure no other service or container occupies those ports, and the VM's clock
  is correct.

For example:

```bash
getent ahostsv4 dash.edgar-treischl.de
ss -ltn '( sport = :80 or sport = :443 )'

git clone https://github.com/edgar-treischl/dash-deploy.git /root/dash-deploy
cd /root/dash-deploy
cp .env.example .env
```

If GitHub requires authentication, authenticate before cloning or pulling.

**Local Docker is not enough for public certificate issuance.** Let's Encrypt
connects to the domain's public port 80, not your laptop's localhost. A local
test needs public DNS and port forwarding to that machine, or a separately
configured development certificate. Do not repoint production DNS just to test
a local container.

## 2. Configure and build the image

Edit `.env`, setting a real contact email and these local-image overrides:

```dotenv
CERTBOT_EMAIL=you@example.com
DOMAIN=dash.edgar-treischl.de
NGINX_IMAGE=dash-deploy:https
NGINX_PULL_POLICY=never
```

Then build and load the settings into your current Bash session:

```bash
docker build -t dash-deploy:https .

set -a
. ./.env
set +a
```

The local build is the reproducible path used on this VM. Alternatively, omit
the two `NGINX_*` overrides to use the published GHCR image. In that case, wait
for the build-and-publish workflow containing these HTTPS changes to succeed,
then run `docker compose pull nginx`.

The Dockerfile generates Nginx configuration from `nginx/nginx.conf.template`
and `nginx/mfes.json` during the image build. Restarting an old image does not
apply template changes. Its self-signed certificates exist only for build-time
validation; the runtime certificate mount hides them.

`DOMAIN` is currently informational: changing it alone does **not** configure
another hostname. The hostname is also specified in `docker-compose.yml`,
`nginx/nginx.conf.template`, and the build-time certificate paths in both
Dockerfiles.

## 3. Test first issuance against staging

Keep Nginx stopped so Certbot can bind port 80:

```bash
docker compose stop nginx

docker compose run --rm -p 80:80 certbot \
  certonly --standalone \
  -d dash.edgar-treischl.de \
  --email "$CERTBOT_EMAIL" \
  --agree-tos --non-interactive --keep-until-expiring \
  --dry-run
```

Continue only if the dry run succeeds. It tests public validation without
saving a usable certificate or requesting a production certificate.

Use staging when repeatedly testing disposable VMs. Destroying a VM does not
reset Let's Encrypt's issuance or failed-validation rate limits.

## 4. Obtain the real certificate

Repeat without `--dry-run`:

```bash
docker compose run --rm -p 80:80 certbot \
  certonly --standalone \
  -d dash.edgar-treischl.de \
  --email "$CERTBOT_EMAIL" \
  --agree-tos --non-interactive --keep-until-expiring
```

Certbot writes the certificate, private key, account, and renewal state under
`./certs`. Do not start Nginx until this succeeds.

## 5. Start HTTPS and configure webroot renewal

```bash
docker compose up -d --wait --wait-timeout 60 nginx
docker compose exec -T nginx nginx -t

curl -I http://dash.edgar-treischl.de/
curl -I https://dash.edgar-treischl.de/
curl -fsS http://127.0.0.1/healthz
```

Expect an HTTP-to-HTTPS redirect, an HTTPS `200`, and `ok` from the healthcheck.
Do not use `curl -k`: certificate trust must work.

Switch the saved renewal configuration from standalone to webroot:

```bash
docker compose run --rm certbot reconfigure \
  --cert-name dash.edgar-treischl.de \
  --webroot -w /var/www/certbot \
  --non-interactive

docker compose run --rm certbot renew --dry-run --non-interactive
```

`reconfigure` validates the new settings against staging before saving them.
Renewal dry runs can include a randomized delay; allow several minutes.
Keep port 80 publicly reachable for future HTTP-01 validations.

After this setup, `docker compose up certbot` should exit successfully, usually
reporting that the certificate is not yet due for renewal. The scheduled
renewal command below is still needed; the Certbot service is not a daemon.

## 6. Schedule renewal on every replacement VM

The Git repository contains the renewal script, **not an installed cron job**.
Create the host-level job again after rebuilding the VM:

```bash
cat > /etc/cron.d/dash-deploy-cert-renew <<'EOF'
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
0 2 * * * root /bin/bash /root/dash-deploy/scripts/renew-certs.sh >> /var/log/dash-deploy-cert-renew.log 2>&1
EOF
chmod 644 /etc/cron.d/dash-deploy-cert-renew
systemctl enable --now cron
```

This checks daily at **02:00 in the VM's timezone**. Adjust the checkout path if
needed. These service commands assume a Debian/Ubuntu-style `cron` service.
Use only one renewal scheduler, rather than installing a duplicate user crontab.

Test the script after the preceding Certbot commands have finished:

```bash
/bin/bash /root/dash-deploy/scripts/renew-certs.sh
```

The script changes into the repository directory, runs webroot renewal, and
reloads Nginx. A failed renewal prevents the reload and exits with an error.
Cron output goes to `/var/log/dash-deploy-cert-renew.log`; monitor it for errors.
Do not run simultaneous Certbot operations against the same certificate store.

## Destroying, restoring, or restarting the VM

| State | In Git? | Action on a fresh VM |
|---|---|---|
| Compose, Dockerfiles, Nginx template, renewal script | Yes | Clone or pull |
| `.env` | No | Recreate from `.env.example` or restore securely |
| Local Docker image | No | Rebuild, or pull the updated published image |
| `certs/`, including private keys and account state | No | Restore securely or issue again |
| `certbot-webroot/` | No | Recreated by Compose; temporary challenges need no backup |
| Host cron job | No | Install step 6 again |

Before destroying a VM, preferably back up `.env` and the **entire** `certs/`
directory to secure storage outside the VM. For example, from the checkout:

```bash
umask 077
tar -czf /root/dash-https-backup.tar.gz .env certs
```

The archive contains private keys: transfer it securely and never commit it.
Do not back up only `certs/live/`; its symlinks need `certs/archive/`.
Avoid taking the backup while Certbot is modifying the files.

On a replacement VM, clone the repository, restore that archive into the
checkout, and rebuild the local image if `.env` selects it:

```bash
cd /root/dash-deploy
tar -xzf /secure/path/dash-https-backup.tar.gz
docker build -t dash-deploy:https .
```

If the restored certificate is still valid, skip first issuance and continue
at step 5, then reinstall the cron job. An expired certificate needs renewal
before relying on HTTPS; use standalone issuance with Nginx stopped.

Without a backup, follow all fresh-VM steps, subject to issuance rate limits.
Deleting containers or running `docker compose down` does not delete the
bind-mounted `certs/` directory. Deleting the VM or that directory does.

For an ordinary restart with the existing `.env`, image, and certificates:

```bash
cd /root/dash-deploy
docker compose up -d nginx
```

If you change the Nginx template while using the local-image override, rebuild
with `docker build -t dash-deploy:https .` and run the startup command again.

## Troubleshooting

```bash
docker compose ps -a
docker compose logs --tail=100 nginx certbot
docker compose exec -T nginx nginx -t
tail -n 100 /var/log/dash-deploy-cert-renew.log
```

| Symptom | Check |
|---|---|
| ACME connection refused or timeout | DNS, public port 80, firewalls, and the standalone server or Nginx actually running |
| ACME challenge returns 404 | Both services mount the same `certbot-webroot/`; the image has the challenge location |
| Nginx cannot load `fullchain.pem` | First issuance succeeded; the complete certificate directory is mounted; `live/` symlinks resolve |
| Port 80 already allocated | Stop the existing listener before standalone issuance; do not stop Nginx for webroot renewal |
| Another Certbot instance is running | Wait for the active operation to finish; do not delete lock files |
| Changes are missing after restart | Rebuild the local image or pull the newly published image, then recreate Nginx |

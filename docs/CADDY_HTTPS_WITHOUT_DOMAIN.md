# HTTPS without a domain: Caddy and same-origin authentication

> Status: optional deployment design, not a confirmed fix for the reported ZHV
> logout. ZHV works in Chrome and Firefox, Safari's tracking-protection toggle
> made no difference, and fresh WebKit tests with synthetic authentication did
> not reproduce the failure. Do not change infrastructure on the assumption
> that the root cause has been established.

- Main issue: same-origin authentication

## Goal

Open the Shell at **https://165.22.158.129**, without buying a domain:

```text
Browser
  |
  | HTTPS, port 443
  v
Caddy
  |-- /auth/* --> https://dash-worker.edgar-treischl.workers.dev/auth/*
  |
  `-- everything else --> existing Nginx --> Shell and MFE assets
```

The browser must request authentication through the IP address, not directly
through the Worker's hostname. Adding HTTPS alone does not fix cross-site cookies.

This guide uses Caddy's internal certificate authority. **Every client device
must trust its root certificate.** This is suitable for a controlled test group,
not a public site where visitors should need no setup.

These are instructions, not changes already applied to the deployment.

## What this setup addresses

The local auth Worker source sets a host-only cookie with:

```text
HttpOnly; Secure; SameSite=Lax; Path=/
```

A browser does not send that Lax cookie on cross-site fetches from the IP-hosted
Shell to the Worker. This policy was demonstrated with a synthetic cookie; the
actual deployed login cookie and failing Safari request have not been captured.
The Shell clears its session if session restoration through `/auth/me` fails.

With the proxy, login and session restoration both use
`https://165.22.158.129/auth/...`. The browser stores the cookie for the IP
address and sends it back to Caddy, which forwards it to the Worker. No cookie
rewriting or `SameSite=None` change is needed.

This would remove cross-site-cookie dependence from authentication. It does not
establish why ZHV alone triggers the reported Safari logout. The ZHV role
selector alone did not reproduce logout during inspection.

## 1. Prepare

You need:

- Docker and Docker Compose on the server and your build machine.
- SSH access to the existing server.
- TCP ports **80 and 443** available on the server.
- The existing deployment checkout and all populated `deployments/*/current/`
  directories on your build machine.

The commands below assume:

- Your local terminal starts in `dash-deploy`.
- The Shell checkout is the sibling directory `../dash`.
- The existing server checkout is `~/dash-deploy`.
- You replace `USER` with your SSH username.

If your server checkout has a different path, substitute it throughout.
Keep the original `docker-compose.yml` unchanged for rollback.

Check Docker locally:

```bash
docker info
```

On macOS, start Docker Desktop first if this fails.

On the server, check whether another service already owns ports 80 or 443:

```bash
sudo ss -ltnp '( sport = :80 or sport = :443 )'
```

If anything is listening, identify it before proceeding; do not stop unrelated
services. Allow inbound TCP 80/443 in the hosting-provider firewall and the
server's existing firewall. Preserve SSH access. Do not enable or reset a
firewall blindly.

## 2. Create the Caddy configuration

In your local `dash-deploy` checkout, create `caddy/Caddyfile`:

```caddyfile
https://165.22.158.129 {
    tls internal

    handle /auth/* {
        reverse_proxy https://dash-worker.edgar-treischl.workers.dev {
            header_up Host {upstream_hostport}
        }
    }

    handle {
        reverse_proxy nginx:80
    }
}
```

Important details:

- Use `handle`, **not `handle_path`**: the Worker needs the `/auth/` prefix.
- The upstream connection uses verified HTTPS. Do not disable TLS verification.
- The upstream Host header identifies the Worker rather than the IP address.
- Caddy forwards `Cookie` and `Set-Cookie` normally.
- Nginx continues to handle existing Shell and MFE routing.
- Do not edit generated Nginx configuration.

## 3. Create a separate HTTPS Compose file

Create `docker-compose.https.yml` in the local deployment checkout:

```yaml
name: confederation-prod

services:
  nginx:
    image: dash-deploy:https
    pull_policy: never
    expose:
      - "80"
    restart: unless-stopped

  caddy:
    image: caddy:2
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./caddy/Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
    depends_on:
      - nginx
    restart: unless-stopped

volumes:
  caddy_data:
  caddy_config:
```

The project name deliberately matches the existing production stack. This
replaces its Nginx container instead of creating an unrelated parallel stack.
Use this file by itself, not as an override merged with `docker-compose.yml`;
merging could retain the old published port.

Nginx has no published host port, so port 9000 is no longer an alternative
browser entry point. Caddy is the only public entry point.

Keep both named volumes. In particular, `/data` holds Caddy's CA and private
keys. **Do not run `docker compose down -v`**: deleting this volume changes the
CA and requires every client to trust a new root certificate.

## 4. Rebuild the Shell for same-origin authentication

From your local deployment checkout:

```bash
cd ../dash
VITE_AUTH_ENABLED=true \
VITE_USE_WORKER_AUTH=true \
VITE_WORKER_URL=https://165.22.158.129 \
yarn build
cd ../dash-deploy
```

The Shell currently constructs requests as `${WORKER_URL}/auth/...`, so the
variable must contain the origin, **without `/auth` and without a trailing slash**.

These are build-time Vite variables. Setting them only in the Nginx or Caddy
container environment will not change an already-built Shell.

This command requires the Shell's existing dependencies. If they are absent,
install them using that repository's Yarn setup, then rerun the build.

No Shell source change is required for this IP-specific configuration.
No MFE rebuild or remote-URL change is required for this authentication fix.
Existing HTTPS GitHub remotes can remain in use.

## 5. Package the rebuilt Shell

Back up the existing Shell artifacts before replacing them:

```bash
tar -czf /tmp/dash-shell-before-https.tgz -C deployments/shell/current .
rsync -a --delete ../dash/dist/ deployments/shell/current/
docker build -t dash-deploy:https .
docker save -o /tmp/dash-deploy-https.tar dash-deploy:https
```

The `rsync --delete` command intentionally replaces only
`deployments/shell/current/`. Check the paths before running it.

The root Dockerfile includes all current MFE artifacts and generates Nginx
configuration from the registry. Confirm those artifact directories are populated
before building.

This guide uses a separate, manually transferred image tag. It does not change
the registry's `latest` image or the existing CI workflow.

## 6. Transfer and start on the server

From your local deployment checkout:

```bash
ssh USER@165.22.158.129 'mkdir -p ~/dash-deploy/caddy'
scp caddy/Caddyfile USER@165.22.158.129:~/dash-deploy/caddy/Caddyfile
scp docker-compose.https.yml USER@165.22.158.129:~/dash-deploy/
scp /tmp/dash-deploy-https.tar USER@165.22.158.129:/tmp/
```

Then connect to the server:

```bash
ssh USER@165.22.158.129
cd ~/dash-deploy
docker load -i /tmp/dash-deploy-https.tar
docker compose -f docker-compose.https.yml config --quiet
docker compose -f docker-compose.https.yml pull caddy
docker compose -f docker-compose.https.yml run --rm --no-deps caddy \
  caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
docker compose -f docker-compose.https.yml up -d
docker compose -f docker-compose.https.yml ps
docker compose -f docker-compose.https.yml logs --tail=80 caddy nginx
```

Confirm Caddy stays running and Nginx becomes healthy. Initial deployment
recreates Nginx, so expect a brief interruption.

For subsequent operations, always specify `-f docker-compose.https.yml`.
Running plain `docker compose up -d` would select the original HTTP stack again.

## 7. Export and trust Caddy's root certificate

On the server:

```bash
cd ~/dash-deploy
docker compose -f docker-compose.https.yml cp \
  caddy:/data/caddy/pki/authorities/local/root.crt \
  /tmp/dash-caddy-root.crt
openssl x509 -in /tmp/dash-caddy-root.crt -noout -fingerprint -sha256
```

On your Mac, in a separate local terminal:

```bash
scp USER@165.22.158.129:/tmp/dash-caddy-root.crt /tmp/dash-caddy-root.crt
openssl x509 -in /tmp/dash-caddy-root.crt -noout -fingerprint -sha256
```

Compare the fingerprints using your trusted SSH connection. Then install the
root certificate on your Mac:

```bash
sudo security add-trusted-cert \
  -d -r trustRoot \
  -k /Library/Keychains/System.keychain \
  /tmp/dash-caddy-root.crt
```

Fully quit and reopen the browser if necessary.

Each other client must also install this public root certificate into its
appropriate trusted-root store. Firefox may require an explicit Authorities
import or configuration to use operating-system roots.

**Distribute only `root.crt`, never private keys or the Caddy data volume.**
Trusting this CA allows it to authenticate sites on that device; restrict access
to the server and its CA keys. Do not rely on clicking through browser warnings.

## 8. Verify the deployment

From your Mac:

```bash
curl --cacert /tmp/dash-caddy-root.crt -I https://165.22.158.129/
curl --cacert /tmp/dash-caddy-root.crt -i https://165.22.158.129/auth/me
curl -I http://165.22.158.129/
```

Expected results:

- HTTPS `/` returns `200` with no certificate error.
- `/auth/me` returns a JSON `401` while unauthenticated. That is expected and
  proves the request reaches the auth endpoint rather than the SPA fallback.
- HTTP redirects to HTTPS.

Then use the browser:

1. Open **https://165.22.158.129/**, without `:9000`.
2. Log in again. Cookies and local storage from the old HTTP origin do not move.
3. Open ZHV, click Start, switch Schule/Schulaufsicht, and navigate within it.
4. Reload the page. You should remain authenticated.
5. Log out, then reload. You should remain logged out.

If checking Network requests, all login/session/logout requests must go to
`https://165.22.158.129/auth/...`, not directly to the Worker hostname.
After login, a browser request to `/auth/me` should return `200`.
The session cookie should belong to `165.22.158.129` and remain HttpOnly,
Secure, and SameSite=Lax. Do not share its value.

The current Worker cookie expires after one hour; this setup does not extend
that lifetime.

## Troubleshooting

| Symptom | Check |
|---|---|
| Certificate warning | Trust the correct Caddy root on that client; confirm `/data` was not replaced. |
| Auth requests still target the Worker directly | Rebuild and deploy the Shell with the build-time variables above; changing container variables is insufficient. |
| `/auth/me` returns HTML | Check Caddy's auth handler, upstream, and that `/auth/` is not stripped. |
| Login succeeds but reload returns to login | Check the browser stored the cookie for the IP and sends it on `/auth/me`; check expiration and Worker validation. |
| `502 Bad Gateway` | Check Caddy/Nginx logs and server connectivity to the Worker. |
| HTTPS works but the old behavior remains | Confirm the browser uses the HTTPS URL without `:9000`, then hard-refresh the Shell. |

The existing Worker CORS middleware does not reject requests based on origin.
Same-origin browser requests through Caddy do not require a new Worker CORS
allowlist entry. Do not rewrite the browser's Origin header just to bypass CORS.

Other browser calls hardcoded to the Worker, such as feedback email submission,
are outside this auth-only proxy and are not changed by these steps.

## Rollback

On the server, restore the original HTTP stack:

```bash
cd ~/dash-deploy
docker compose -f docker-compose.https.yml stop caddy
docker compose -f docker-compose.yml up -d --no-deps --pull never nginx
```

This uses the original registry image still present on the server. Keep that
image until the HTTPS deployment is accepted. It restores
`http://165.22.158.129:9000`, including its previous cross-site session limitation.
The Caddy data volumes remain available for a later retry.

If HTTPS is abandoned permanently, remove this CA from each client's trusted
roots as well. If you also need to restore local Shell artifacts, use the
backup from step 5; do not overwrite unrelated changes.

## References

- [Caddy automatic HTTPS and local certificate trust](https://caddyserver.com/docs/automatic-https#local-https)
- [Caddy TLS directive](https://caddyserver.com/docs/caddyfile/directives/tls)
- [Caddy reverse proxy](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy)
- Auth cookie: `../dash-worker/src/auth.ts`, `setSessionCookie`.
- Shell auth URL: `../dash/src/platform/workerApi.ts`.
- Shell session restoration: `../dash/src/hooks/useAuthSession.ts`.

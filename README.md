# SSL Renewal Toolkit

Centralized SSL/TLS certificate automation for one **main server** and multiple **node servers**.

- Main server issues and renews certificates with Certbot + Cloudflare DNS challenge.
- Node servers receive renewed certificates over SSH and use them in Nginx.
- Nodes do **not** renew locally.
- Certificate expiry, key matching, fleet consistency and optional live TLS checks.
- Independent systemd monitor with Telegram alerts before expiry and on failures.
- Staged deployment with validation and rollback on activation errors.

This repository keeps the existing Bash workflow and improves safety, docs, and installation UX.

---

## One-line install

> Security note: Review `bootstrap.sh` before running remote shell commands: [https://github.com/indie-master/SSL-Renewal/blob/main/bootstrap.sh](https://github.com/indie-master/SSL-Renewal/blob/main/bootstrap.sh)

### Main server

Using `curl`:

```bash
curl -fsSL https://raw.githubusercontent.com/indie-master/SSL-Renewal/main/bootstrap.sh | sudo bash -s -- https://github.com/indie-master/SSL-Renewal.git main
```

Using `wget`:

```bash
wget -qO- https://raw.githubusercontent.com/indie-master/SSL-Renewal/main/bootstrap.sh | sudo bash -s -- https://github.com/indie-master/SSL-Renewal.git main
```

### Node server

Using `curl`:

```bash
curl -fsSL https://raw.githubusercontent.com/indie-master/SSL-Renewal/main/bootstrap.sh | sudo bash -s -- https://github.com/indie-master/SSL-Renewal.git node
```

Using `wget`:

```bash
wget -qO- https://raw.githubusercontent.com/indie-master/SSL-Renewal/main/bootstrap.sh | sudo bash -s -- https://github.com/indie-master/SSL-Renewal.git node
```


## After install: what to do next

### Main server

1. Check paths:
   ```bash
   ssl-renewal paths
   ```
2. Configure:
   ```bash
   ssl-renewal edit-config
   ```
3. Add Cloudflare token:
   ```bash
   nano /root/.secrets/certbot/cloudflare.ini
   chmod 600 /root/.secrets/certbot/cloudflare.ini
   ```
4. Add nodes:
   ```bash
   nano /etc/ssl-renewal/nodes.txt
   ```
5. Check:
   ```bash
   ssl-renewal doctor
   ```
6. Issue certificate:
   ```bash
   ssl-renewal issue
   ```
7. Deploy:
   ```bash
   ssl-renewal deploy
   ```
8. Dry-run:
   ```bash
   ssl-renewal dry-run
   ```

### Node server

- Run the installer as `node`.
- Ensure nginx uses the certificate paths managed by main:
  ```nginx
  ssl_certificate     /etc/letsencrypt/live/<PRIMARY_DOMAIN>/fullchain.pem;
  ssl_certificate_key /etc/letsencrypt/live/<PRIMARY_DOMAIN>/privkey.pem;
  ```
- Test and reload nginx:
  ```bash
  nginx -t && systemctl reload nginx
  ```

## Architecture

```text
                           +----------------------+
                           |   Cloudflare DNS     |
                           |  API Token (main)    |
                           +----------+-----------+
                                      |
                                      | dns-01 challenge
                                      v
+----------------------+      +----------------------+      +----------------------+
| Main server          | SSH  | Node 1               | ...  | Node N               |
| - certbot issue      +----->| - receives cert      |      | - receives cert      |
| - renew hook deploy  |      | - nginx -t && reload |      | - nginx -t && reload |
| - optional telegram  |      | - local renew off    |      | - local renew off    |
+----------+-----------+      +----------------------+      +----------------------+
           |
           v
 /etc/letsencrypt/renewal-hooks/deploy/ssl-renewal-deploy.sh
 triggers deploy-certs.sh after successful renewals
```

---

## Repository layout

- `install.sh` — interactive installer for `main` and `node`
- `scripts/ssl-renewal` — CLI entrypoint
- `scripts/lib.sh` — shared helpers and validations
- `scripts/deploy-certs.sh` — sync certs to nodes and reload Nginx safely
- `scripts/node-prep.sh` — disable local renewal on nodes
- `scripts/node-nginx-patch.sh` — preview/apply nginx cert path rewrites
- `scripts/disable-renew-on-nodes.sh` — remote renewal disable from main
- `scripts/telegram-notify.sh` — optional Telegram notification sender
- `smoke-test.sh` — shell syntax smoke checks

---

## Prerequisites

- Ubuntu/Debian (apt-based)
- Root access
- Nginx on nodes
- SSH connectivity from main to nodes
- Cloudflare-managed DNS for every zone included in the certificate

Installed automatically by `install.sh`:

- `curl`, `openssh-client`, `openssh-server`, `rsync`, `jq`, `snapd`
- `certbot` (snap)
- `certbot-dns-cloudflare` plugin

---

## GitHub-first bootstrap

### Option A: clone + install (recommended)

```bash
git clone https://github.com/indie-master/SSL-Renewal.git ssl-renewal
cd ssl-renewal
chmod +x install.sh
sudo ./install.sh main
```

### Option B: short bootstrap (review before running)

```bash
# Prefer the one-line install commands above for remote bootstrap installs.
```

> Security note: Always review scripts before executing bootstrap one-liners.


### Option C: helper bootstrap script

```bash
chmod +x bootstrap.sh
./bootstrap.sh https://github.com/indie-master/SSL-Renewal.git main
```

---

## Installation

## 1) Main server install

```bash
sudo ./install.sh main
```

Installer flow:

1. Installs dependencies
2. Installs Certbot + Cloudflare plugin
3. Collects:
   - primary domain (example: `example.com`)
   - optional extra primary domains (example: `example.net,example.org`)
   - DNS propagation wait seconds
   - target cert path for nodes
   - optional regional wildcard prefixes (example: `region1,region2`)
4. Cloudflare token onboarding (immediate or deferred)
5. Node list entry (`user@host` per line)
6. Optional SSH key bootstrap with `ssh-copy-id`
7. Optional Telegram setup
8. Installs deploy hook in `/etc/letsencrypt/renewal-hooks/deploy/`
9. Optionally issues certificate and deploys to nodes

## 2) Node install

```bash
sudo ./install.sh node
```

Installer flow:

1. Writes node role config
2. Prepares cert target path
3. Disables local certbot timers/hooks
4. Optionally patches nginx certificate paths

---

## Cloudflare API Token

Required minimum permissions for every zone used by `PRIMARY_DOMAIN` and `EXTRA_DOMAINS_CSV`:

- `Zone -> DNS -> Edit`
- `Zone -> Zone -> Read`

All domains in the certificate must be hosted in Cloudflare or otherwise accessible through the same Cloudflare API token. For example, a certificate covering `example.com`, `example.net`, and `example.org` requires token access to all three zones.

Token file location on main:

```bash
/root/.secrets/certbot/cloudflare.ini
```

Required permissions:

```bash
chmod 600 /root/.secrets/certbot/cloudflare.ini
```

### Flow A: token provided during install

Choose **yes** when installer asks `Add Cloudflare API Token now?`. If `/root/.secrets/certbot/cloudflare.ini` already contains a real token, the installer keeps it unchanged and prints `Existing Cloudflare credentials found, keeping them.`. Replacing an existing real token requires explicit confirmation and creates a timestamped backup such as `/root/.secrets/certbot/cloudflare.ini.bak.YYYYMMDD-HHMMSS` before writing the new token.

### Flow B: token added after install

Choose **no** during install; a placeholder file will be created only when credentials do not already exist. Existing real credentials are preserved.

Then set token later:

```bash
sudo nano /root/.secrets/certbot/cloudflare.ini
# dns_cloudflare_api_token = <REAL_TOKEN>

ssl-renewal cloudflare-help
ssl-renewal doctor
ssl-renewal issue
```

---

## Multi-domain wildcard certificates

SSL Renewal separates the first certificate domain from the Certbot lineage. `PRIMARY_DOMAIN` is the first SAN requested (and is normally used as the certificate CN), while `CERT_NAME` controls Certbot's `--cert-name` and therefore the stable lineage/path under `/etc/letsencrypt/live/`. If `CERT_NAME` is omitted, it falls back to `PRIMARY_DOMAIN` for backward compatibility. You can add more domains with `EXTRA_DOMAINS_CSV`.

For every domain in `PRIMARY_DOMAIN` plus `EXTRA_DOMAINS_CSV`, `ssl-renewal issue` requests:

- the base domain, such as `example.com`
- the direct wildcard, such as `*.example.com`
- every regional wildcard from `REGION_WILDCARDS_CSV`, such as `*.de.example.com`

Example `/etc/ssl-renewal/config.env` values:

```bash
PRIMARY_DOMAIN="example.net"
CERT_NAME="example.com"
EXTRA_DOMAINS_CSV="example.com,example.org"
REGION_WILDCARDS_CSV="de,sk,us,msk"
```

In the example above, Certbot keeps the existing lineage `example.com` and the files remain under `/etc/letsencrypt/live/example.com/`, while `example.net` is requested first and the SAN list also includes `example.com` and `example.org` with their wildcard and regional wildcard names. CSV values are trimmed, empty values are ignored, and duplicate `-d` entries are avoided. The Cloudflare token must have access to every DNS zone used by these domains.

---

## Telegram forum topics

Telegram notifications can be sent either to a normal chat/supergroup or to a specific forum topic.

For a normal chat, configure only:

```bash
TELEGRAM_CHAT_ID="-1001234567890"
```

For a forum topic, also set the real Telegram `message_thread_id`:

```bash
TELEGRAM_CHAT_ID="-1001234567890"
TELEGRAM_MESSAGE_THREAD_ID="123"
```

The thread ID is not the visual position of the topic. To discover it, send a message to the target topic and inspect the Bot API `getUpdates` response for `message_thread_id`. If `TELEGRAM_MESSAGE_THREAD_ID` is empty or omitted, notifications are sent to the chat's General topic/default conversation.

---


## Certificate health and monitoring

`ssl-renewal status` shows the validity period in UTC, whole days remaining, certificate subject, issuer and SHA-256 fingerprint. The leaf certificate is also checked against its private key. On main, the certificate must contain all configured DNS SANs (extra SANs are allowed); missing required names block deployment.

```bash
ssl-renewal check          # local certificate and key
ssl-renewal check --fleet  # main certificate + SSH checks on every configured node
ssl-renewal notify-test    # fails if Telegram cannot deliver
```

The check exits with 0 (healthy), 1 (warning), 2 (critical or fleet/endpoint failure), or 3 (invalid or unreadable local certificate/configuration). Default thresholds in `/etc/ssl-renewal/config.env`:

```bash
CERT_WARN_DAYS="21"
CERT_CRITICAL_DAYS="7"
```

Enable the independent monitor on main **after** confirming the CLI and Telegram settings:

```bash
ssl-renewal monitor
ssl-renewal monitor-enable
systemctl list-timers --all ssl-renewal-monitor.timer
journalctl -u ssl-renewal-monitor.service -n 50 --no-pager
```

It runs every six hours, including missed scheduled runs after downtime. It checks expiry, the renewal timer, the last available renewal service result, the deployed chain and key, pending deployment journals and Nginx service state. Problems are reported to the configured Telegram chat/topic and journal. Identical incidents are suppressed for six hours; changed incidents and recovery are reported. The monitor does not issue certificates or reload services.

For actual served-certificate checks, optionally create `/etc/ssl-renewal/endpoints.txt` (or set `ENDPOINTS_FILE`), one direct-origin address and SNI name per line:

```text
# address:port              TLS server name
192.0.2.10:443               app.example.com
node2.example.net:443        app.example.com
```

Use endpoints that are supposed to serve the exact managed certificate. CDN edge endpoints may intentionally present a different certificate. The check verifies the public trust chain, SNI hostname and SHA-256 leaf fingerprint. Without the file, the live TLS check is explicitly skipped.

Disable scheduled monitoring with `ssl-renewal monitor-disable`. The Certbot renewal schedule is independent and is not changed.

## Deployment safety

Deploy takes a private snapshot and checks the certificate validity and key match before contacting any node. Each node receives a unique private staging directory, validates the incoming certificate and key, backs up the old files (including symlinks), and tests and reloads Nginx. If activation fails, the previous files are restored and Nginx is reloaded where possible. Failed nodes are reported separately and deployments use bounded SSH timeouts and strict host-key checking.

The Telegram deployment summary includes the exact validity dates, remaining days, certificate health, and counts of successful/failed nodes. Notification failure does not invalidate a successful deployment; it is logged separately.

A durable journal records the original files before the first replacement. If the remote transaction is interrupted, the next reconciliation or explicit recovery restores the previous pair before proceeding. Restoration does not consume backups, so an interrupted restoration can be retried. When Nginx was active before deployment but stopped after an interruption, recovery can start it after restoring the old files and passing `nginx -t`. A normal deployment refuses to start an inactive Nginx service.

The two file replacements are not one atomic filesystem operation, and deployment is not globally atomic across the fleet. Recovery assumes the target filesystem and its durable journal survive. Ambiguous or damaged journals require manual investigation. A successful reload is not a public TLS handshake; configure endpoint checks for that additional assurance.

### Local Nginx activation on main

If main also serves the managed certificate, explicitly set the TLS server name in `/etc/ssl-renewal/config.env`:

```bash
LOCAL_NGINX_TLS_SNI="app.example.com"
LOCAL_NGINX_TLS_PORT="443"
```

The port defaults to 443. Before enabling this option, verify that the local Nginx configuration references `CERT_DIR/fullchain.pem` and `CERT_DIR/privkey.pem`, and that a trusted TLS handshake to the loopback address with the configured SNI serves the managed certificate. An empty SNI keeps the feature disabled.

Normal deployment tests and reloads the active local Nginx, then verifies the trusted TLS leaf fingerprint. Reconciliation skips the local reload if the live leaf already matches, and retries activation if it does not. Local activation failures are reported in the deployment result and Telegram; delivery to other nodes continues. This does not start a stopped local Nginx or modify Certbot's certificate files, lineage or symlinks.

### Automatic delivery retry

After a controlled deployment test, enable reconciliation explicitly on main:

```bash
ssl-renewal reconcile          # compare and deliver only where required
ssl-renewal reconcile-enable   # repeat every 15 minutes
ssl-renewal reconcile-disable
ssl-renewal recover            # restore pending transactions without issuing a certificate
```

Reconciliation uses the validated certificate already on main; it never invokes Certbot or ACME. It probes each node before transfer, skips matching pairs on healthy nodes, and does not replace a matching pair merely because Nginx is unhealthy. Failed nodes are retried on subsequent runs. A pending transaction is recovered before the next activation. The retry timer is separate from the monitoring and Certbot timers, and remains disabled until explicitly enabled.

If the source certificate is invalid or missing, reconciliation refuses to distribute it; explicit recovery remains available. Unjournaled staging directories older than 24 hours are cleaned on subsequent remote operations, while recent uploads and unresolved journals are retained. The retry timer uses the currently configured node inventory. Review that inventory and the authoritative main certificate before enabling automatic writes.

Telegram alerts for repeated reconciliation failures are deduplicated for six hours, with recovery notifications when delivery succeeds. Notification state is stored in a private local state directory (`STATE_DIR`, default `/opt/ssl-renewal/state`); failed sends do not advance that state.

---

## SSH onboarding for nodes

Installer behavior on main:

- Generates `/root/.ssh/id_ed25519` if missing
- Optionally runs `ssh-copy-id` for each node
- If automatic deployment fails (e.g., password auth disabled), installer:
  - prints the public key
  - prints manual `authorized_keys` instructions
  - continues without crashing

Manual method:

```bash
# On main
cat /root/.ssh/id_ed25519.pub

# On each node (as target user)
mkdir -p ~/.ssh && chmod 700 ~/.ssh
echo '<PASTE_PUBLIC_KEY_HERE>' >> ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
```

---

## CLI usage

```bash
ssl-renewal help
ssl-renewal doctor
ssl-renewal status
ssl-renewal check [--fleet]
ssl-renewal monitor
ssl-renewal monitor-enable
ssl-renewal monitor-disable
ssl-renewal start
ssl-renewal stop
ssl-renewal restart
ssl-renewal reload
ssl-renewal enable
ssl-renewal disable
ssl-renewal issue
ssl-renewal dry-run
ssl-renewal deploy
ssl-renewal reconcile
ssl-renewal recover
ssl-renewal reconcile-enable
ssl-renewal reconcile-disable
ssl-renewal notify-test
ssl-renewal edit-config
ssl-renewal paths
ssl-renewal patch-nginx
ssl-renewal patch-nginx --apply
ssl-renewal disable-node-renew
ssl-renewal cloudflare-help
ssl-renewal cleanup-legacy-hooks
```

---

## Operational workflow

1. Issue/renew cert on main (`ssl-renewal issue`)
2. Certbot deploy hook triggers `deploy-certs.sh` after renewals
3. Main copies `fullchain.pem` + `privkey.pem` to nodes
4. Node validates `nginx -t` before reload
5. Optional Telegram message sent with success/failure summary

---

## First-run checklist

1. `ssl-renewal doctor`
2. `ssl-renewal status`
3. `ssl-renewal dry-run`
4. `ssl-renewal deploy`
5. Validate Nginx on nodes

---

## Troubleshooting

See `docs/TROUBLESHOOTING.md`.

---

## Security notes

- Keep Cloudflare token only on main server.
- Keep `config.env` and Cloudflare credentials at mode `600`.
- Prefer dedicated SSH deploy user with limited rights where possible.
- Do not commit secrets or real infrastructure names to Git.

---

## Upgrade / rollback / uninstall

See `docs/OPERATIONS.md`.

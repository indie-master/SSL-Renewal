# Installation

[Русский](ru/INSTALLATION.md) · [Home](../README.en.md)

## Before you begin

Choose one main server and one or more trusted Nginx nodes. Main holds the ACME account, Cloudflare token and authoritative certificate. Nodes receive the same private key: compromise of one node can affect every hostname on that certificate. Do not mix unrelated tenants.

Use an apt-based Linux host with working systemd and snapd. Ubuntu 22.04 and 24.04 are the CI targets. Root privileges are required for installation and normal deployment. Make sure Nginx is installed and running on each node; the toolkit does not provision Nginx. Use the existing main/node layout only for servers you control.

Back up existing Nginx configuration, Certbot renewal definitions, certificate archives and keys, and SSH configuration. If migrating an existing Certbot installation, note its lineage and paths, and review the installer: it installs the snap variant and links /usr/bin/certbot to it. Do not casually mix snap and distribution Certbot packages. Do not mask an independent renewal service on a shared server.

## Step 1. Prepare DNS and credentials

Every requested base domain needs to be accessible through the same Cloudflare API token. Follow [Cloudflare setup](CLOUDFLARE.md). DNS-01 does not require the ACME server to reach your web server on port 80. Public authoritative DNS must resolve the challenge records.

## Step 2. Install on main

From an interactive terminal:

```bash
git clone https://github.com/indie-master/SSL-Renewal.git
cd SSL-Renewal
sudo bash install.sh main
```

For reproducibility, review a specific commit and check it out before installation. The initial installer is not an upgrade tool.

| Installer prompt | Example | Meaning |
| --- | --- | --- |
| Primary domain | example.com | First requested DNS name |
| Certbot certificate name / lineage | example.com | Existing stable lineage, if migrating |
| Extra primary domains | example.net | Optional additional base domains, comma separated |
| DNS propagation seconds | 120 | Time allowed for DNS-01 records to propagate |
| Certificate path used on nodes | /etc/letsencrypt/live/example.com | Target directory on each node |
| Regional wildcard prefixes | eu,us | Generates *.eu.example.com etc.; review the suggested default before accepting |
| Cloudflare API token | Enter privately | Needed for issuance; existing real credentials can be retained |
| Telegram bot token, chat ID, thread ID | Optional | Notifications; thread ID is not a chat ID |
| Node list | root@node1.example.com | One SSH destination per line; finish with an empty line |

The installer writes the configuration, copies runtime files, offers SSH onboarding and registers a Certbot deploy hook. Choose carefully whether to disable node renewal after the first successful deployment. This masks known Certbot units and can affect unrelated lineages on those nodes. If credentials are ready, the installer can make a real issuance request. Defer issuance and deployment if the nodes are not prepared. Deploy hooks can run on successful issuance, so prepare or defer the node inventory accordingly.

## Step 3. Prepare the nodes

A persistent agent is not needed. Choose either manual preparation or install the CLI with:

```bash
sudo bash install.sh node
```

Run it from a reviewed repository checkout on the node. Enter the exact target directory configured on main. The node installation disables known local renewal units and offers Nginx certificate-path patching. Decline automatic patching unless you have reviewed its scope and backups.

For existing nodes, arrange privileged [SSH access](SSH-ONBOARDING.md) and a writable destination directory. Confirm all required commands are installed: bash, openssl, sha256sum, flock, sync, mktemp, stat, cp, mv, nginx and systemctl. The managed service must already be running. Test its current configuration with nginx -t.

For an existing running Nginx, point the intended server blocks to the target certificate after the files are available; keep a working configuration during preparation. Example:

```nginx
ssl_certificate     /etc/letsencrypt/live/example.com/fullchain.pem;
ssl_certificate_key /etc/letsencrypt/live/example.com/privkey.pem;
```

If bootstrapping a new Nginx with no certificate, start from a valid temporary configuration (for example HTTP only), deliver the certificate, then configure the TLS virtual hosts. Do not configure missing certificate paths and expect Nginx to start. Validate with nginx -t before reload.

## Step 4. Verify the first deployment

On main, under root:

```bash
ssl-renewal paths
ssl-renewal status
# If no suitable certificate exists, after preparing DNS and nodes:
ssl-renewal issue
ssl-renewal doctor
ssl-renewal dry-run
ssl-renewal deploy
ssl-renewal check --fleet
```

Doctor checks for an existing certificate and is not expected to pass before first issuance. The dry-run uses Certbot's renewal workflow; it does not prove a real deployment to nodes. Review its output separately. A real issue can already trigger deployment through the hook. Do not repeat issuance just to retry delivery.

Set up optional direct TLS endpoints and Telegram using [configuration](CONFIGURATION.md). After accepting the deployment, explicitly enable monitoring and reconciliation if desired. See [operations](OPERATIONS.md) for the checks, schedule and rollback.

## Existing installations

Do not repeat provisioning. Use a reviewed checkout and sudo bash install.sh upgrade after taking backups and checking that no deployment or renewal is active. The runtime-only upgrade does not install dependencies or change existing configuration.

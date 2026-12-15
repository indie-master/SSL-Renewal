<p align="center">
  <img src="assets/logo.svg" alt="SSL Renewal Toolkit" width="850">
</p>
<p align="center">
  <a href="https://github.com/indie-master/SSL-Renewal/actions/workflows/ssl-renewal-checks.yml"><img src="https://github.com/indie-master/SSL-Renewal/actions/workflows/ssl-renewal-checks.yml/badge.svg?branch=main" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-36b89a" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/shell-Bash-293e52" alt="Bash">
  <img src="https://img.shields.io/badge/platform-Linux-293e52" alt="Linux">
  <a href="https://github.com/indie-master/SSL-Renewal/stargazers"><img src="https://img.shields.io/github/stars/indie-master/SSL-Renewal?style=flat" alt="GitHub stars"></a>
</p>
<p align="center">
  <a href="README.md">Русский</a> · <strong>English</strong>
  · <a href="https://github.com/indie-master/SSL-Renewal/issues">Issues</a>
  · <a href="https://github.com/indie-master/SSL-Renewal/fork">Fork</a>
</p>

# SSL Renewal Toolkit

**One certificate authority workflow. One main server. A fleet of Nginx nodes.**

SSL Renewal is a lightweight, self-hosted Bash toolkit for issuing, renewing and distributing TLS certificates. Certbot handles ACME issuance through Cloudflare DNS-01; SSL Renewal handles the operational work around it: delivery, activation, monitoring and recovery.

It is designed for administrators who share a managed certificate across several trusted servers and prefer a small, inspectable tool over another control panel or database.

[Quick start](#quick-start) · [Configuration](#configuration) · [Upgrade](#upgrade-to-the-latest-version) · [Monitoring](#monitoring-and-reconciliation) · [Documentation](#documentation) · [Contributing](#contributing-and-license)

## Why SSL Renewal?

| Capability | What it means in practice |
| --- | --- |
| Centralized renewal | One main server holds the Cloudflare token and runs Certbot. |
| Multi-domain and wildcard SANs | Request base domains, wildcards and optional regional wildcards in one certificate. |
| Stable certificate lineage | Keep existing certificate paths even when the primary DNS name changes. |
| Guarded deployment | Check certificate/key/SANs, transfer to private staging, test and reload Nginx, roll back on activation errors. |
| Recoverable transactions | Retain a durable journal and backups for interrupted remote activation. |
| Delivery reconciliation | Retry unsynchronized nodes without new ACME requests; skip matching healthy nodes. |
| Real TLS monitoring | Check expiration, key/chain consistency, renewal service state and explicitly configured origin TLS endpoints. |
| Telegram | Receive deployment summaries, expiry warnings, incident and recovery notifications, including forum topics. |
| In-place upgrade | Back up runtime files without replacing configuration, credentials or certificate files. |

## How it works

```mermaid
flowchart TD
    DNS["Cloudflare DNS-01"] <--> CB["Certbot / Let's Encrypt"]
    subgraph MAIN["Main server"]
      CB --> HOOK["Deploy hook"]
      HOOK --> DEP["Validate and snapshot"]
      RETRY["Reconcile · 15 min"] --> DEP
      MON["Monitor · 6 h"]
      DEP --> LOCAL["Optional local Nginx"]
    end
    DEP -->|SSH / SCP| N1["Node A · Nginx"]
    DEP -->|SSH / SCP| N2["Node B · Nginx"]
    DEP -->|SSH / SCP| NN["Node N · Nginx"]
    MON -->|SSH + TLS/SNI| N1
    MON -->|SSH + TLS/SNI| N2
    MON -->|SSH + TLS/SNI| NN
    MON -->|TLS/SNI| LOCAL
    MON --> TG["Telegram Bot API"]
    DEP --> TG
```

The main server is the only renewal authority for the managed certificate. Nodes receive its certificate chain **and private key**, so all nodes must belong to the same trusted security boundary. The monitor is read-only with respect to certificates and Nginx; reconciliation can change remote files and reload services. Both additional timers are opt-in.

## Requirements

| Component | Requirement |
| --- | --- |
| Operating system | apt-based Linux with systemd; automated tests on Ubuntu 22.04 and 24.04 LTS |
| Main | Root privileges, Certbot with Cloudflare DNS plugin, outbound HTTPS, SSH access to nodes |
| Nodes | Running Nginx managed by systemd, Bash, OpenSSL, OpenSSH and GNU core utilities; privileged SSH account |
| DNS | Cloudflare DNS API access to every requested zone |
| Optional | Telegram bot and chat/topic; direct TLS endpoint inventory |

Debian is an intended apt-based target, but does not currently have a dedicated CI matrix. Snapd must be supported for the installer's Certbot setup. Containers without a working systemd/snap environment and other DNS providers are outside the tested setup.

## Quick start

> [!IMPORTANT]
> Use a dedicated test host or maintenance window. The installer provisions packages, may enable renewal, may issue a real certificate, and offers actions that affect Nginx and node renewal. Read the script and [installation guide](docs/INSTALLATION.md) first. Do not use the initial installer to upgrade an existing installation.

### 1. Prepare the main server

```bash
git clone https://github.com/indie-master/SSL-Renewal.git
cd SSL-Renewal
# Review the code and select a reviewed commit if pinning the installation.
sudo bash install.sh main
```

The installer asks for the first DNS name, Certbot lineage, optional extra zones, regional wildcards, certificate path on nodes, Cloudflare credentials, SSH destinations and optional Telegram settings. It may offer issuance and deployment. Use only DNS zones you control.

Cloudflare token permissions: **Zone → DNS → Edit** and **Zone → Zone → Read**, scoped to the required zones. See [token setup](docs/CLOUDFLARE.md).

### 2. Prepare each node

On a node that needs the local CLI:

```bash
git clone https://github.com/indie-master/SSL-Renewal.git
cd SSL-Renewal
sudo bash install.sh node
```

Use the same target path as on main. The node installer disables known local Certbot units; do not use it on a server that must independently renew unrelated certificates. Existing Nginx nodes may instead be prepared manually: install prerequisites, establish trusted SSH, create the destination directory and plan the Nginx configuration. No persistent SSL Renewal agent is required for delivery.

### 3. Verify, then deploy

Run as root on main after completing SSH and DNS setup:

```bash
ssl-renewal paths
ssl-renewal status
ssl-renewal doctor
# Only if the required certificate does not exist or its SAN set must change:
ssl-renewal issue
ssl-renewal dry-run
ssl-renewal deploy
ssl-renewal check --fleet
```

The doctor expects an existing certificate; a missing certificate is normal before first issuance. `issue` makes a real Certbot request and can trigger the deploy hook. Inspect its result before repeating deployment. Prepare Nginx before a deployment, and avoid reloading it against files that have not yet been delivered.

### Alternative bootstrap

Download the helper, review it, then execute it from an interactive terminal:

```bash
curl -fsSLo ssl-renewal-bootstrap.sh \
  https://raw.githubusercontent.com/indie-master/SSL-Renewal/main/bootstrap.sh
less ssl-renewal-bootstrap.sh
sudo bash ssl-renewal-bootstrap.sh https://github.com/indie-master/SSL-Renewal.git main
```

Use `node` as the last argument for the node role. The helper clones the default branch and is not a pinned release installer. Prefer clone + reviewed commit for repeatable deployments.

## Configuration

The root-owned configuration is `/etc/ssl-renewal/config.env`. Example settings, not a complete replacement for the installer-generated file:

```bash
PRIMARY_DOMAIN="example.com"
CERT_NAME="example.com"
EXTRA_DOMAINS_CSV="example.net"
REGION_WILDCARDS_CSV="eu,us"
CERT_DIR="/etc/letsencrypt/live/example.com"
TARGET_DIR="/etc/letsencrypt/live/example.com"
DNS_PROPAGATION_SECONDS="120"
CERT_WARN_DAYS="21"
CERT_CRITICAL_DAYS="7"
```

Here, each base domain receives its own base SAN, direct wildcard and `*.eu.<domain>` / `*.us.<domain>` SANs. A wildcard covers one DNS label, not every nested name. `CERT_NAME` is the Certbot lineage, not a guarantee of the certificate subject CN. Preserve it and the existing paths when migrating.

The node inventory is `/etc/ssl-renewal/nodes.txt`:

```text
root@node1.example.com
root@node2.example.net
```

See [all configuration settings](docs/CONFIGURATION.md), including Telegram, local Nginx activation and origin TLS inventory.

## Monitoring and reconciliation

After a controlled deployment and verified Telegram delivery:

```bash
ssl-renewal monitor
ssl-renewal monitor-enable
ssl-renewal reconcile
ssl-renewal reconcile-enable
systemctl list-timers --all | grep -E 'certbot|ssl-renewal'
```

The monitor checks every six hours; reconciliation is scheduled every 15 minutes. Persistent systemd timers can run after missed schedules, with a randomized delay. Neither mechanism requests a new certificate.

Example health report (illustrative, not a screenshot of a real server):

```text
Certificate status: HEALTHY
SAN coverage: OK
Expires (UTC): 2027-04-01 12:00:00
Days remaining (whole days): 75
Fleet: 2/2 verified, 0 failed
TLS endpoints: 3/3 verified, 0 failed
```

Configure `endpoints.txt` to verify the certificate actually served, not just files on disk. A matching remote disk pair does not guarantee a successful TLS activation; if the served leaf remains stale, the monitor alerts but reconciliation currently does not force a reload of that matching remote pair.

## Daily operations

| Command | Purpose |
| --- | --- |
| `ssl-renewal status` | Local status and validity dates |
| `ssl-renewal check --fleet` | Main, remote files and configured TLS endpoints |
| `ssl-renewal notify-test` | Confirm Telegram API delivery |
| `ssl-renewal dry-run` | Test Certbot renewal using its dry-run workflow |
| `ssl-renewal reconcile` | Recover pending work and retry needed delivery |
| `ssl-renewal deploy` | Force delivery of the current certificate and reload |
| `ssl-renewal recover` | Restore interrupted remote transactions |
| `ssl-renewal help` | Complete command list |

To update an existing installation, use a reviewed checkout and `sudo bash install.sh upgrade`, **not** `install.sh main`. Read [upgrade and rollback](docs/OPERATIONS.md) before upgrading.

## Upgrade to the latest version

Already installed? Do not repeat initial provisioning. Use a fresh main-branch checkout in a maintenance window, after checking that no operations are running:

```bash
git clone --branch main --single-branch https://github.com/indie-master/SSL-Renewal.git SSL-Renewal-update
cd SSL-Renewal-update
git rev-parse HEAD
sudo bash install.sh upgrade
sudo ssl-renewal about
sudo ssl-renewal check --fleet  # on main
```

The runtime upgrade preserves configuration, credentials, certificates and timers. It does not issue, deploy or reload Nginx. Nodes without an installed CLI need no separate update. See [upgrade and rollback instructions](docs/OPERATIONS.md#upgrade-process).

## Technology

| Technology | Role |
| --- | --- |
| [GNU Bash](https://www.gnu.org/software/bash/) + coreutils / util-linux | Installer, CLI, locks, staging and recovery |
| [Certbot](https://certbot.eff.org/) / [Let's Encrypt](https://letsencrypt.org/) | ACME certificate issuance and renewal |
| [Cloudflare DNS plugin](https://certbot-dns-cloudflare.readthedocs.io/) | DNS-01 wildcard validation |
| [OpenSSH](https://www.openssh.com/) | Authenticated SSH and SCP transport |
| [OpenSSL](https://www.openssl.org/) | X.509, public-key and live TLS validation |
| [Nginx](https://nginx.org/) | TLS termination and graceful reload |
| [systemd](https://systemd.io/) | Scheduling, service state and journals |
| [curl](https://curl.se/) / [jq](https://jqlang.org/) / [Telegram Bot API](https://core.telegram.org/bots/api) | Notifications and API response handling |
| [GitHub Actions](https://github.com/indie-master/SSL-Renewal/actions) | Automated syntax and isolated regression tests |

## Documentation

| English | Русский |
| --- | --- |
| [Installation](docs/INSTALLATION.md) | [Установка](docs/ru/INSTALLATION.md) |
| [Configuration & CLI](docs/CONFIGURATION.md) | [Настройки и CLI](docs/ru/CONFIGURATION.md) |
| [Cloudflare credentials](docs/CLOUDFLARE.md) | [Токен Cloudflare](docs/ru/CLOUDFLARE.md) |
| [SSH onboarding](docs/SSH-ONBOARDING.md) | [Настройка SSH](docs/ru/SSH-ONBOARDING.md) |
| [Operations, upgrades & rollback](docs/OPERATIONS.md) | [Эксплуатация и обновления](docs/ru/OPERATIONS.md) |
| [Troubleshooting](docs/TROUBLESHOOTING.md) | [Диагностика](docs/ru/TROUBLESHOOTING.md) |

## Security and project maturity

Review the [security policy](SECURITY.md) before deployment. Keep API tokens and private keys out of Git and logs; verify SSH host keys independently. Use a single managed certificate only within a trusted fleet. Do not disable node renewal on hosts with unrelated certificates.

Tests cover certificate health, Telegram API handling, SSH command serialization, interrupted activation and rollback, scheduling and local activation logic. They use isolated fixtures, not a real ACME account. A controlled deployment to a main host and ten nodes has also been accepted; this is not a benchmark, guarantee of zero downtime or proof of disk power-loss durability. The next actual unattended ACME renewal was not part of that acceptance.

The two-file replacement is not globally atomic. Recovery requires an intact journal and filesystem. Multiple independent managed lineages and automatic remote served-leaf repair are not implemented. See [operations](docs/OPERATIONS.md).

## Contributing and license

Created and maintained by **[indie-master](https://github.com/indie-master)**. Thanks to everyone who reports bugs, reviews changes and contributes code or documentation. The [GitHub contributors graph](https://github.com/indie-master/SSL-Renewal/graphs/contributors) reflects repository history.

Contributions are welcome: [contribution guide](CONTRIBUTING.md) · [changelog](CHANGELOG.md) · [report an issue](https://github.com/indie-master/SSL-Renewal/issues/new).

Licensed under the [MIT License](LICENSE), copyright © 2026 indie-master. Third-party components retain their own licenses; see [third-party notices](THIRD_PARTY.md). This project is not affiliated with Let's Encrypt, Cloudflare or Telegram.

<p align="center"><a href="https://github.com/indie-master/SSL-Renewal"><img src="assets/icon.svg" width="54" alt="SSL Renewal"></a><br>Built for operators who want fewer certificate surprises.</p>

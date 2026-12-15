# Configuration & CLI reference

[Русский](ru/CONFIGURATION.md) · [Home](../README.en.md)

Configuration is sourced as Bash code from /etc/ssl-renewal/config.env. It must be root-owned and private (0600). Never accept an untrusted file, paste credentials in an issue, or evaluate configuration from an external service. Edit with ssl-renewal edit-config; keep a protected backup. Do not replace the complete file with this reference.

| Variable | Meaning / default |
| --- | --- |
| ROLE | main or node |
| APP_DIR, ETC_DIR | /opt/ssl-renewal and /etc/ssl-renewal |
| PRIMARY_DOMAIN | First requested domain; not a CN guarantee |
| CERT_NAME | Certbot lineage; falls back to PRIMARY_DOMAIN if omitted |
| EXTRA_DOMAINS_CSV | Additional base domains |
| REGION_WILDCARDS_CSV | Optional regional prefixes, e.g. eu,us |
| CERT_DIR | Authoritative certificate directory; on node, local certificate directory |
| TARGET_DIR | Destination on each node |
| CLOUDFLARE_CREDENTIALS | /root/.secrets/certbot/cloudflare.ini |
| DNS_PROPAGATION_SECONDS | 60 by default; adjust to DNS behavior |
| NODES_FILE | /etc/ssl-renewal/nodes.txt |
| LOG_DIR | /opt/ssl-renewal/logs |
| CERT_WARN_DAYS, CERT_CRITICAL_DAYS | 21, 7; nonnegative integers with critical <= warning <= 3650 |
| TELEGRAM_ENABLED | 1 to enable; 0 disables |
| TELEGRAM_BOT_TOKEN | Bot token, secret |
| TELEGRAM_CHAT_ID | Destination chat or supergroup ID |
| TELEGRAM_MESSAGE_THREAD_ID | Optional positive forum topic ID |
| ENDPOINTS_FILE | Optional path; defaults to /etc/ssl-renewal/endpoints.txt |
| LOCAL_NGINX_TLS_SNI | Optional loopback SNI on main; empty disables local activation |
| LOCAL_NGINX_TLS_PORT | 443 by default |
| STATE_DIR | /opt/ssl-renewal/state; private notification state |

## Domains and paths

For each base domain the tool requests the base, its direct wildcard and every configured regional wildcard. Changing PRIMARY_DOMAIN alone must not accidentally change CERT_NAME or CERT_DIR. If adding domains, scope the token first and inspect the actual SAN set after issuance. CERT_NAME is a Certbot identifier, not a CA promise about CN.

## Node inventory

One SSH destination per line, blank lines and comments are ignored during runtime deployment:

```text
root@node1.example.com
root@node2.example.net
```

Runtime uses BatchMode and StrictHostKeyChecking=yes. Confirm trust under the same root account that runs the timers. Use a private, root-controlled target directory with consistent paths on all nodes. Do not put shell fragments in the inventory.

## Telegram

Create a bot with BotFather, add it to the destination and grant it permission to send messages. Store the token only in config.env, not in command history. Example (replace the dummy values):

```bash
TELEGRAM_ENABLED="1"
TELEGRAM_BOT_TOKEN="<BOT_TOKEN>"
TELEGRAM_CHAT_ID="-1001234567890"
TELEGRAM_MESSAGE_THREAD_ID="42"
```

Leave the thread ID empty for an ordinary chat or General topic. For a forum topic, send a command addressed to the bot inside that topic and inspect message_thread_id in the Bot API update. Use getUpdates only when no webhook or competing polling integration is active. Do not remove an existing webhook just to discover an ID. Verify with ssl-renewal notify-test and confirm the message arrives in the intended topic.

## TLS endpoint inventory

Add one direct origin address:port and TLS server name per line:

```text
127.0.0.1:443 app.example.com
192.0.2.10:443 app.example.com
node2.example.net:443 app.example.net
```

Use only names covered by your certificate and endpoints expected to serve its exact leaf. CDN edges may serve a different certificate. IPv6 addresses use brackets. Protect the file with mode 0600. The check validates trust, hostname and fingerprint. Without the file, the check is skipped. Maintain it whenever adding/removing nodes. For local Nginx activation on main, explicitly set LOCAL_NGINX_TLS_SNI to the verified loopback name and optionally its port.

## Commands

| Command after ssl-renewal | Purpose / side effect |
| --- | --- |
| help, about | Help and project identity; no installed configuration required |
| status, paths | Display local status and configuration paths |
| doctor | Basic installed prerequisites and file checks |
| check, check --fleet | Health check; fleet mode is for main |
| monitor | Health check plus incident/recovery notification (main) |
| monitor-enable / monitor-disable | Enable / disable independent monitor timer (main) |
| reconcile / reconcile-enable / reconcile-disable | Recover and retry delivery; enable/disable its timer (main) |
| recover | Restore pending remote journals (main; writes files) |
| issue | Real certificate request (main); may trigger deploy hook |
| dry-run | Certbot renewal test (main) |
| deploy | Force delivery of existing certificate (main) |
| notify-test | Test Telegram and return failure on API error |
| start / stop | Start or stop the Certbot timer (main) |
| enable | Enable Certbot timer at boot (main) |
| disable | Disable/stop Certbot timer on main; mask known renewal units on node |
| restart | Restart detected Certbot service and timer (main); may run renewal |
| reload | Reload local Nginx |
| edit-config | Edit config.env |
| patch-nginx / patch-nginx --apply | Preview / apply Nginx path rewrite; inspect backups |
| disable-node-renew | Disable known local Certbot renewal units on the host where invoked |
| cloudflare-help | Token guidance without requiring installation |
| cleanup-legacy-hooks | Back up and disable recognized legacy certs-sync hooks |

Health check exit codes: 0 healthy; 1 warning (including empty fleet inventory); 2 critical or fleet/TLS failure; 3 invalid certificate or configuration. Status is informational, not a substitute for check. Monitor alerts may change private notification state, but do not modify certificates or Nginx. The CLI's human-readable output remains English; both documentation languages describe the same commands.

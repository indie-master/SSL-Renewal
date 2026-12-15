# Troubleshooting

[Русский](ru/TROUBLESHOOTING.md) · [Home](../README.en.md)

Start with ssl-renewal status, ssl-renewal check --fleet and the logs, rather than requesting a new certificate.

| Symptom | Check |
| --- | --- |
| Doctor fails | Certbot, dns-cloudflare, token file, certificate and timer. A missing certificate is expected before first issuance. |
| Cloudflare auth error | Token value, DNS Edit, Zone Read and every required zone. |
| DNS-01 NXDOMAIN / SERVFAIL | Authoritative delegation, TXT records, DNSSEC and domain status. Propagation delay cannot fix broken delegation. |
| SSH unreachable | Routing, port, authorized_keys, trusted known_hosts and BatchMode. Do not bypass strict checking. |
| nginx -t fails | Configuration error, file/directory permissions, certificate/key consistency. |
| Pending journal | Preserve the stage and use recover in a maintenance window. Stop if journals are ambiguous. |
| TLS fingerprint mismatch | SNI, origin address, CDN, selected virtual host, actual activation. |
| Telegram API error | Token, bot permissions, chat ID, separate thread ID, outbound HTTPS. |
| TLS check skipped | Check endpoints.txt / ENDPOINTS_FILE. |
| Timer not working | systemctl list-timers --all, is-enabled and service journal. |

## Useful diagnostics

```bash
ssl-renewal check --fleet
ssl-renewal notify-test
journalctl -u ssl-renewal-monitor.service -n 50 --no-pager
journalctl -u ssl-renewal-reconcile.service -n 50 --no-pager
systemctl list-timers --all
```

On a node under a privileged account, inspect nginx -t and systemctl is-active nginx. After fixing delivery, run reconcile on main. If disk files match but served TLS is stale, inspect Nginx and perform an approved reload of the affected node only. With LOCAL_NGINX_TLS_SNI configured, main can retry its own local activation.

Before reporting an issue, redact real IPs, domains, credentials, config.env contents and private keys. Never publish bash -x output containing secrets. Include OS, commit, role, command, expected and actual behavior.

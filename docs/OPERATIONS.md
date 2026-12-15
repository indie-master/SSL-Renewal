# Operations, Upgrade, Rollback

## Normal operations

- Issue/renew now: `ssl-renewal issue`
- Test renewal flow: `ssl-renewal dry-run`
- Push current certs: `ssl-renewal deploy`
- Retry delivery only where required: `ssl-renewal reconcile`
- Recover pending deployment journals: `ssl-renewal recover`
- Automatic delivery retry: `ssl-renewal reconcile-enable`, `ssl-renewal reconcile-disable`
- Health check: `ssl-renewal doctor`
- Certificate validity and key check: `ssl-renewal check`
- Fleet consistency and optional TLS endpoints: `ssl-renewal check --fleet`
- Independent monitor: `ssl-renewal monitor`, `ssl-renewal monitor-enable`, `ssl-renewal monitor-disable`

## Add a domain after install

1. Edit `/etc/ssl-renewal/config.env`.
2. Add the new domain to `EXTRA_DOMAINS_CSV`. For example:

   ```bash
   PRIMARY_DOMAIN="example.com"
   EXTRA_DOMAINS_CSV="example.net,example.org"
   ```

3. Ensure the Cloudflare token has `Zone -> DNS -> Edit` and `Zone -> Zone -> Read` access to every zone in `PRIMARY_DOMAIN` and `EXTRA_DOMAINS_CSV`.
4. Issue the expanded certificate:

   ```bash
   ssl-renewal issue
   ```

5. If dry-run fails with `NXDOMAIN` for newly added wildcard domains, increase `DNS_PROPAGATION_SECONDS` to `180` or `300`. Existing Certbot renewal files may also need `dns_cloudflare_propagation_seconds = 180`; this is usually Cloudflare/Let's Encrypt secondary DNS validation timing.
6. Deploy the updated certificate to nodes:

   ```bash
   ssl-renewal deploy
   ```


## Disable old `/opt/certs-sync` hooks safely

Use the built-in helper on the main server:

```bash
ssl-renewal cleanup-legacy-hooks
```

The helper does not delete legacy files without a backup. It:

- backs up `/opt/certs-sync` to `/root/old-certs-sync-backup/certs-sync.TIMESTAMP` when it exists
- moves old hooks under `/etc/letsencrypt/renewal-hooks` that reference `/opt/certs-sync` or `certs-sync` into that backup
- renames `/opt/certs-sync` to `/opt/certs-sync.disabled.TIMESTAMP`
- leaves `/etc/letsencrypt/renewal-hooks/deploy/ssl-renewal-deploy.sh` intact

## Disable local renewals on nodes

From main:

```bash
ssl-renewal disable-node-renew
```

On a specific node:

```bash
/opt/ssl-renewal/node-prep.sh --disable-renew-only
```

## Upgrade process

Use a reviewed release or commit and a maintenance window. Do not run the initial installer on an existing installation: it is intended for provisioning.

```bash
git pull --ff-only
sudo ./install.sh upgrade
ssl-renewal status
ssl-renewal check --fleet   # on main
ssl-renewal notify-test    # if Telegram is enabled
```

The runtime-only upgrade makes a private backup under `/opt/ssl-renewal/.upgrade-backup.*` and leaves configuration, credentials, certificates, hooks and timers unchanged. It does not issue a new certificate. Existing nodes which only receive files over SSH do not require a separate installation. Check the existing `CERT_NAME`, `CERT_DIR` and `TARGET_DIR` before issuing.

After verifying Telegram delivery, enable the monitor explicitly on main. Check its journal and next run. Do not enable unattended monitoring until the fleet and optional endpoint inventory are correct.

After a controlled deployment and recovery acceptance test, enable the optional reconciliation timer separately:

```bash
ssl-renewal reconcile
ssl-renewal reconcile-enable
systemctl list-timers --all ssl-renewal-reconcile.timer
journalctl -u ssl-renewal-reconcile.service -n 50 --no-pager
```

The scheduler retries delivery every 15 minutes and does not issue certificates. Disable it before planned node maintenance. Both timers and Certbot renewal are independent.

## Main server TLS activation

For a main server that also uses the managed certificate, configure `LOCAL_NGINX_TLS_SNI` and optionally `LOCAL_NGINX_TLS_PORT` (default 443). Verify loopback TLS/SNI and managed Nginx certificate paths before enabling. Use `ssl-renewal reconcile` to check the local activation without reloading an already synchronized service. During a controlled deployment, expect a successful local Nginx reload and a verified trusted TLS fingerprint. Check the full fleet and configured endpoints afterwards.

An empty SNI disables local activation. If the local reload fails, the deployment reports failure even if remote nodes succeed; reconciliation can retry. Certbot retains ownership of its certificate files. A remote node whose disk files match but whose served TLS certificate differs is reported by the endpoint monitor; the remote reconciliation probe does not automatically reload a matching pair in that case.

## Rollback

- Keep backup of `/etc/ssl-renewal/config.env` before upgrades.
- For nginx path patch rollbacks, use backups from:
  - `/root/nginx-ssl-renewal-backup-<timestamp>/`
- Restore previous scripts in `/opt/ssl-renewal/` from backup or version control during a maintenance window (disable the new monitor first if reverting to a version without it).
- A failed node activation attempts to restore its previous certificate and key. After a process interruption, run `ssl-renewal recover` to restore pending transactions, even if the source certificate is unavailable. Reconciliation also recovers pending transactions before activation. If recovery is incomplete, inspect the reported private `.ssl-renewal-stage.*` directory; never remove a pending journal blindly.
- Disable reconciliation and monitoring before rolling back to a runtime that lacks those commands. Preserve pending journals and private backups.
- Node renewal disable now masks the known Certbot units without deleting renewal definitions, archives or hooks. Review any separately configured cron jobs manually.

## Uninstall (manual)

0. Disable scheduled reconciliation and monitoring with `ssl-renewal reconcile-disable` and `ssl-renewal monitor-disable` if enabled. Remove their four systemd unit files and run `systemctl daemon-reload` if uninstalling completely.
1. Remove CLI symlink: `/usr/local/bin/ssl-renewal`
2. Remove app files: `/opt/ssl-renewal`
3. Remove config: `/etc/ssl-renewal`
4. Optionally remove certbot deploy hook:
   `/etc/letsencrypt/renewal-hooks/deploy/ssl-renewal-deploy.sh`

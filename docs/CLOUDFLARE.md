# Cloudflare Token Setup

[Русский](ru/CLOUDFLARE.md) · [Home](../README.en.md)

Certbot creates temporary TXT records for DNS-01 validation. Wildcards can be issued without opening an HTTP port for ACME validation. Use a scoped API token, not a Global API Key.

## Where to create token

1. Sign in to Cloudflare.
2. Open **My Profile** -> **API Tokens**.
3. Click **Create Token**.
4. Use template **Edit zone DNS** or build custom token.

## Minimum permissions

The token must grant these permissions to every zone used by SSL Renewal:

- `Zone -> DNS -> Edit`
- `Zone -> Zone -> Read`

## Zone scope

Set `Zone Resources` to all zones that appear in `PRIMARY_DOMAIN` and `EXTRA_DOMAINS_CSV`. All domains in the certificate must be hosted in Cloudflare or otherwise accessible through the same token.

Example multi-domain certificate configuration:

```bash
PRIMARY_DOMAIN="example.com"
EXTRA_DOMAINS_CSV="example.net,example.org"
REGION_WILDCARDS_CSV="de,sk,us"
```

For this example, the same token needs DNS Edit and Zone Read access to:

- `example.com`
- `example.net`
- `example.org`

## File location on main server

```bash
/root/.secrets/certbot/cloudflare.ini
```

Expected content:

```ini
dns_cloudflare_api_token = <YOUR_TOKEN>
```

Permissions:

```bash
chmod 600 /root/.secrets/certbot/cloudflare.ini
```

## Validate token

`ssl-renewal doctor` checks local prerequisites and files, not API authorization. If a certificate already exists, use `ssl-renewal dry-run` to test renewal. For a first certificate, run `ssl-renewal issue` only after preparing the nodes: this is a real issuance request and may trigger deployment.

Check authoritative DNS delegation, zone status, CAA and DNSSEC if validation fails. A longer propagation wait can help delayed TXT records but cannot repair invalid tokens or broken delegation. Existing lineages may retain their own renewal settings. See [troubleshooting](TROUBLESHOOTING.md).

[Plugin documentation](https://certbot-dns-cloudflare.readthedocs.io/) · [Cloudflare token documentation](https://developers.cloudflare.com/fundamentals/api/get-started/create-token/)

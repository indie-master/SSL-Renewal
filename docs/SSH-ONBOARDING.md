# SSH onboarding

[Русский](ru/SSH-ONBOARDING.md) · [Home](../README.en.md)

Main uses SSH and SCP to deliver the certificate chain and private key. No persistent node agent is required. The account must be able to write to the protected destination directory and validate/reload Nginx. The current runtime does not provide a restricted sudo wrapper; standard installation uses root or equivalent privileges.

The installer can generate /root/.ssh/id_ed25519 if missing and offer ssh-copy-id. Do not enable password-based root login just to onboard a node.

## Establish host trust

On the node through a trusted console:

```bash
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

Connect from main as root and verify the offered fingerprint independently before accepting it. Investigate changed host keys; never bypass strict host-key checking.

## Install the public key

On main as root, if the key does not exist:

```bash
ssh-keygen -t ed25519 -f /root/.ssh/id_ed25519
```

Unattended timers require non-interactive authentication. Protect the private key and plan for agent availability; the installer generates a key without a passphrase by default. Prefer a dedicated deployment key where possible. If existing access permits:

```bash
ssh-copy-id -i /root/.ssh/id_ed25519.pub root@node1.example.com
```

Otherwise retrieve only the public key with cat /root/.ssh/id_ed25519.pub and add it to the destination account's authorized_keys using a trusted console. Set the SSH directory to 0700 and authorized_keys to 0600. Never copy the private key.

## Verify

From main under the same root account that runs the timers:

```bash
ssh -o BatchMode=yes -o StrictHostKeyChecking=yes root@node1.example.com 'hostname; nginx -t'
```

Add the verified destination to /etc/ssl-renewal/nodes.txt. Resolve connectivity, permissions and known_hosts failures before attempting deployment.

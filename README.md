# Orkio self-host

[![Release](https://img.shields.io/github/v/release/orkio-si/selfhost?label=release&color=2f5bff)](https://github.com/orkio-si/selfhost/releases/latest)
[![Signed release](https://github.com/orkio-si/selfhost/actions/workflows/release.yml/badge.svg)](https://github.com/orkio-si/selfhost/actions/workflows/release.yml)
[![Build attestation](https://img.shields.io/badge/build-attested-2f5bff)](https://github.com/orkio-si/selfhost/attestations)

![Every release is built from public source, signed with Orkio's release key, and verified on your server before anything changes.](assets/verify.jpg)

Run your Orkio team's box on a server you own. Your code, chats and sign-ins stay on that server; Orkio runs the app, the team and the connection to it.

Everything that runs on your server is in this repository. Each release is signed with Orkio's release key and carries GitHub's build attestation, so you can check what you run instead of trusting it.

## Contents

- [Requirements](#requirements)
- [Install](#install)
- [Verify](#verify)
- [Orkio's release key](#orkios-release-key)
- [What it changes on your server](#what-it-changes-on-your-server)
- [What Orkio can and cannot do](#what-orkio-can-and-cannot-do)
- [Options](#options)
- [Updates](#updates)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)
- [Security](#security)
- [License](#license)

## Requirements

- Debian 12 or Ubuntu 22.04 or newer, with root access.
- At least 4 GB of memory.
- A fixed public IPv4 address.
- The SSH port reachable from Orkio's two addresses, `13.140.142.248` and `5.189.185.244`. Nothing else needs to be open.
- An install code from the Orkio app, under **Connect your server**. It works once and expires after 24 hours.

## Install

```
curl -fsSL https://github.com/orkio-si/selfhost/releases/download/v1.0.2/selfhost.sh | sudo bash -s -- --token <install code>
```

The starter is pinned to release `v1.0.2`. It downloads that release, checks Orkio's signature and the checksum, lists every change it is about to make, and asks before it makes any. If a check fails, nothing is installed.

The Orkio app gives you this line with your code filled in. For a server that is being created, put the same line with `--yes` in its cloud-init user data.

Prefer not to pipe a download into a shell? Follow [Verify](#verify): it is the same install, one step at a time.

## Verify

Every step uses tools Debian and Ubuntu already have. Steps 1 to 4 need no root, so you can run them as an ordinary user, or on another machine, before anything touches the server.

1. Download the release.

   ```
   V=v1.0.2
   R=https://github.com/orkio-si/selfhost/releases/download/$V
   curl -fsSLO "$R/orkio-selfhost-$V.tar.gz" -O "$R/SHA256SUMS" -O "$R/SHA256SUMS.sig"
   ```

2. Check Orkio's signature on the checksums. This is the check that says the release came from Orkio. Compare the key in `allowed_signers` with [Orkio's release key](#orkios-release-key) first.

   ```
   curl -fsSLO "https://raw.githubusercontent.com/orkio-si/selfhost/$V/allowed_signers"
   ssh-keygen -Y verify -f allowed_signers -I release@orkio.si -n orkio-selfhost -s SHA256SUMS.sig < SHA256SUMS
   ```

   It prints `Good "orkio-selfhost" signature for release@orkio.si`. Anything else: stop.

3. Check the download against the signed checksums. On its own a checksum only says the file was not damaged on the way; after step 2 it says the file is the one Orkio signed.

   ```
   sha256sum -c --ignore-missing SHA256SUMS
   ```

4. Optional, with the [GitHub CLI](https://cli.github.com): check that GitHub built the tarball from this repository's tagged source.

   ```
   gh attestation verify "orkio-selfhost-$V.tar.gz" --repo orkio-si/selfhost
   ```

5. Read the plan, then install.

   ```
   tar -xzf "orkio-selfhost-$V.tar.gz" && cd "orkio-selfhost-$V"
   sudo ./install-selfhost.sh --plan
   sudo ./install-selfhost.sh --token <install code>
   ```

   `--plan` lists what would change on this server and changes nothing.

## Orkio's release key

```
release@orkio.si namespaces="orkio-selfhost" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIE+vEsK/x19fk4l82Mhb/tHq8m0K5Iailmmb6k+rNVYg
```

Fingerprint: `SHA256:Nx6B2T1n/m6Xrqdr4oCKzfURdtyEgaomdNwFrDqHUrs`

The same key is published in three places, so that changing one of them is not enough to pass a false key off as Orkio's: the `allowed_signers` file in this repository, https://orkio.si/keys, and the Self-host page of the Orkio app. They should match.

The private half is held only by this repository's release workflow, which runs for a version tag and only after an Orkio maintainer approves it. If the key ever changes, the new key is announced in a release signed with the old one.

## What it changes on your server

`sudo ./install-selfhost.sh --plan` prints the exact list for your server. In short:

- Installs Docker from Docker's signed apt repository, and `curl`, `jq` and `gnupg`, if they are missing.
- Writes `/usr/local/sbin/orkio-node` (the box manager), `/usr/local/sbin/fw-boxes.sh` (the box firewall), three systemd units that run them at boot, and `/etc/orkio-node.conf`.
- Adds two keys to root's `authorized_keys`. Each runs one fixed command and is accepted from one address only (`restrict,from=…,command=…`).
- If root may not sign in at all (`PermitRootLogin no`), allows root by key only (`PermitRootLogin prohibit-password`). Passwords stay off.
- If ufw is on, opens the SSH port to Orkio's two addresses only.
- Tells Orkio the server's address, SSH host key and port, and how much memory and how many CPUs boxes may use.

Your box lives under `/opt/orkio-boxes`, on its own disk image and its own network.

## What Orkio can and cannot do

Orkio reaches your server through the two keys above and nothing else. Neither can open a shell, forward a port or run a command other than its own.

| Key, accepted from             | Can                                                                               | Cannot                                                                                                                     |
| ------------------------------ | --------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| Provisioning, `13.140.142.248` | Open, start, stop, resize and remove your team's box; read its memory and CPU use | Copy the box's files or logs off your server: `orkio-node` refuses `backup` and `logs` to this key on a self-hosted server |
| Deploy, `5.189.185.244`        | Send box image and box manager updates; read capacity and box status              | Touch a box                                                                                                                |

Orkio does not back up a self-hosted box. Backups and logs are yours to take, as root on your own server:

```
echo '{}' | sudo orkio-node status                                # lists your box and its id
echo '{"id":"<box id>"}' | sudo orkio-node backup > box.tar.gz
echo '{"id":"<box id>"}' | sudo orkio-node logs
```

The box firewall keeps a box away from the rest of your server and your network: a box cannot connect to the host itself, to another box or to a private address. It reaches the public internet, and Orkio's services on port 443.

One limit to know about: an update that arrives through the deploy key runs as root. See [Updates](#updates).

## Options

| Option                 | What it does                                                                                                                             |
| ---------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `--token <code>`       | The install code from the Orkio app.                                                                                                     |
| `--plan`               | Lists the changes for this server and stops.                                                                                             |
| `--yes`                | Does not ask before installing. For cloud-init, where there is no terminal.                                                              |
| `--capacity <MB>`      | Memory boxes may use. The default is the server's memory less 1 GB.                                                                      |
| `--subnet <172.x>`     | The range box networks are taken from, `172.16` to `172.31`. The default is `172.20`; change it if that range is in use on your network. |
| `--dns-allow "<ip> …"` | Private DNS servers boxes may query, when your resolver is on a private address.                                                         |
| `--uninstall`          | Removes everything this installer added.                                                                                                 |

## Updates

Orkio sends box image and box manager updates through the deploy key. Today those updates are not yet checked against the release key on your server, so they rest on the security of Orkio's deploy server. Checking them on your server, the same way the installer is checked, is the next change to this repository. Until then, the installer and each release here are what you can verify yourself.

## Troubleshooting

```
sudo orkio-node doctor
```

It prints a plain-text summary: version, server, firewall, box health, network from the box, and recent warnings. It contains no secrets and none of your code. Send it to Orkio when something looks wrong.

If the installer stops, it says at which line and nothing is left half connected: fix what it reports and run it again with the same install code. Steps that are already done are skipped.

## Uninstall

End self-host in the Orkio app first; Orkio then removes your box. After that:

```
curl -fsSL https://github.com/orkio-si/selfhost/releases/download/v1.0.2/selfhost.sh | sudo bash -s -- --uninstall
```

This removes the box manager, the firewall rules, the systemd units, Orkio's two keys (also from the backups of `authorized_keys` it made), the box images and the log. Docker and your own files stay.

## Security

Report a vulnerability through https://orkio.si/contact and say it is about security. Please don't open a public issue for it.

## License

Copyright Orkio. The source is published so that you can read and verify what runs on your server. It is not an open source license: all rights are reserved.

This repository is published from Orkio's own source by its release process. Pull requests are not merged here; send changes and questions through https://orkio.si/contact.

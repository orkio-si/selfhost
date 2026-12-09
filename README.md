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
- [The orkio command](#the-orkio-command)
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
- An install code from the Orkio app, under **Connect your server**. It works once and expires after 24 hours. You can also install first and connect later.

## Install

```
curl -fsSL https://github.com/orkio-si/selfhost/releases/download/v1.2.0/selfhost.sh | sudo bash
```

The starter is pinned to release `v1.2.0`. It downloads that release, checks Orkio's signature and the checksum, and only then runs the installer. If a check fails, nothing is installed.

The installer asks for your install code, lists every change it is about to make, and asks before it makes any. Leave the code empty to install now and connect later with `sudo orkio connect`.

The Orkio app gives you the same line with your code already in it:

```
curl -fsSL https://github.com/orkio-si/selfhost/releases/download/v1.2.0/selfhost.sh | sudo bash -s -- --token <install code>
```

For a server that is being created, put that line with `--yes` in its cloud-init user data.

Prefer not to pipe a download into a shell? Follow [Verify](#verify): it is the same install, one step at a time.

## Verify

Every step uses tools Debian and Ubuntu already have. Steps 1 to 4 need no root, so you can run them as an ordinary user, or on another machine, before anything touches the server.

1. Download the release.

   ```
   V=v1.2.0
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
   sudo ./install-selfhost.sh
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
- Writes `/usr/local/bin/orkio` (the [orkio command](#the-orkio-command)) and `/etc/profile.d/orkio-welcome.sh` (the welcome screen; `--no-welcome` leaves it out).
- Writes `/etc/orkio`: Orkio's release key and the release this server runs, which is what later box manager updates are checked against.
- Adds two keys to root's `authorized_keys`. Each runs one fixed command and is accepted from one address only (`restrict,from=…,command=…`).
- If root may not sign in at all (`PermitRootLogin no`), allows root by key only (`PermitRootLogin prohibit-password`). Passwords stay off.
- If ufw is on, opens the SSH port to Orkio's two addresses only.
- When you connect it: tells Orkio the server's address, SSH host key and port, and how much memory and how many CPUs boxes may use.

Your box lives under `/opt/orkio-boxes`, on its own disk image and its own network.

## What Orkio can and cannot do

Orkio reaches your server through the two keys above and nothing else. Neither can open a shell, forward a port or run a command other than its own.

| Key, accepted from             | Can                                                                                                                                                                                  | Cannot                                                                                                                     |
| ------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------- |
| Provisioning, `13.140.142.248` | Open, start, stop, resize and remove your team's box; read its memory and CPU use                                                                                                    | Copy the box's files or logs off your server: `orkio-node` refuses `backup` and `logs` to this key on a self-hosted server |
| Deploy, `5.189.185.244`        | Send a box image; send a box manager update, which your server installs only if it is a release signed with [Orkio's release key](#orkios-release-key); read capacity and box status | Touch a box, or change the box manager with anything that is not a signed release                                          |

Orkio does not back up a self-hosted box. Backups and logs are yours to take, as root on your own server:

```
echo '{}' | sudo orkio-node status                                # lists your box and its id
echo '{"id":"<box id>"}' | sudo orkio-node backup > box.tar.gz
echo '{"id":"<box id>"}' | sudo orkio-node logs
```

The box firewall keeps a box away from the rest of your server and your network: a box cannot connect to the host itself, to another box or to a private address (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `100.64.0.0/10`, link-local and cloud metadata at `169.254.0.0/16`). It cannot send mail on port 25. It reaches the public internet, and Orkio's services on port 443.

You don't have to take that on trust. The firewall reads its own rules back from the kernel after applying them and fails loudly if one is missing, and you can ask it at any time:

```
sudo fw-boxes.sh check
```

To see it from the inside, try to reach your own network from the box. Each of these should fail:

```
sudo docker exec orkio-<box id> timeout 3 bash -c 'exec 3<>/dev/tcp/<a private address>/22' && echo OPEN || echo closed
```

The box itself runs as a container with a read-only root, every capability dropped and no new privileges, so the box image has no way onto the server around it.

## The orkio command

```
orkio              the welcome screen
orkio status       this server, its connection to Orkio, the firewall and the box manager
orkio apps         your team's box and every other container on this server
orkio logs         the box's output        -n <lines>   -f follow   --daemon the daemon's log
orkio connect      connect this server to your Orkio team with an install code
orkio doctor       a summary to send Orkio when something is wrong
orkio help
```

It only reads, except `connect`. Most of it reads Docker and so needs root: `sudo orkio status`. Orkio's keys never run it, so nothing about it can lock Orkio or you out.

The welcome screen is `orkio` with no arguments, shown when you sign in:

```
  ◉ orkio  self-host

  Welcome to srv-01.

  Orkio        ● connected
  Box          ● running
  Containers   1 running
  CPU          ██░░░░░░░░  12%  4 cores
  Memory       ███░░░░░░░  2.4 / 7.8 GB
  Uptime       5 days

  orkio status · orkio apps · orkio logs · orkio help
```

It prints only to the terminal of an interactive sign-in, so `scp`, `sftp`, `rsync` and commands run over `ssh` never see it. To turn it off, remove `/etc/profile.d/orkio-welcome.sh`, or `touch ~/.hushlogin` for one account. Colour follows `NO_COLOR`.

## Options

| Option                 | What it does                                                                                                                             |
| ---------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `--token <code>`       | The install code from the Orkio app. Without it the installer asks, and an empty answer installs without connecting.                     |
| `--plan`               | Lists the changes for this server and stops.                                                                                             |
| `--yes`                | Does not ask before installing. For cloud-init, where there is no terminal.                                                              |
| `--capacity <MB>`      | Memory boxes may use. The default is the server's memory less 1 GB.                                                                      |
| `--subnet <172.x>`     | The range box networks are taken from, `172.16` to `172.31`. The default is `172.20`; change it if that range is in use on your network. |
| `--dns-allow "<ip> …"` | Private DNS servers boxes may query, when your resolver is on a private address.                                                         |
| `--no-welcome`         | Leaves out the welcome screen at sign-in.                                                                                                |
| `--uninstall`          | Removes everything this installer added.                                                                                                 |

## Updates

Updates arrive through the deploy key, and they are two different things.

**The box manager** (`orkio-node`, with the `orkio` command and the box firewall) runs as root, so your server takes a new one only as a release from this repository: the files with the signed checksums that name them. It checks the signature against the release key in `/etc/orkio`, checks the files against the checksums, and refuses a release older than the one it runs. Anything else sent as an update is refused, on every self-host server, so Orkio's deploy server alone cannot change what runs as root on yours. A new firewall is applied and checked, and the previous one is put back if the new one does not hold. Each update is a release you can read here first.

**The box image** is not signed by the release key. Docker checks the image's layers against their digests when it is loaded, which shows the image arrived intact, not who built it. It is built by Orkio and runs only inside your team's box, as the confined container described above, not as root on your server. What it can reach from there is your box's own files and the public internet. Signing it is planned.

A server installed before release `v1.1.0` has no release key and takes no box manager update until you run the current installer on it once.

`orkio version` prints the release your server runs, and `/var/log/orkio-node.log` records each update.

## Troubleshooting

```
sudo orkio status
sudo orkio doctor
```

`orkio status` shows what is running. `orkio doctor` prints a plain-text summary: version, server, firewall, box health, network from the box, and recent warnings. It contains no secrets and none of your code. Send it to Orkio when something looks wrong.

If the installer stops, it says at which line and nothing is left half connected: fix what it reports and run it again with the same install code. Steps that are already done are skipped.

## Uninstall

End self-host in the Orkio app first; Orkio then removes your box. After that:

```
curl -fsSL https://github.com/orkio-si/selfhost/releases/download/v1.2.0/selfhost.sh | sudo bash -s -- --uninstall
```

This removes the box manager, the `orkio` command and the welcome screen, the firewall rules, the systemd units, `/etc/orkio`, Orkio's two keys (also from the backups of `authorized_keys` it made), the box images and the log. Docker and your own files stay.

## Security

Report a vulnerability through https://orkio.si/contact and say it is about security. Please don't open a public issue for it.

## License

Copyright Orkio. The source is published so that you can read and verify what runs on your server.

This repository is published from Orkio's own source by its release process. Pull requests are not merged here; send changes and questions through https://orkio.si/contact.

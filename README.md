# Orkio self-host

![Every release is built from public source, signed with Orkio's release key, and verified on your server before anything changes.](assets/verify.png)

This connects a server of yours to your Orkio team. Your team's box (its code, chats and sign-ins) then runs on that server; Orkio runs the app, the team and the connection. You get the install code from the Orkio app, under **Connect your server**.

Everything that runs on your server is in this repository. Each release is signed with Orkio's release key and carries GitHub's build attestation, so you can check what you run instead of trusting it.

## What it changes

Run `sudo ./install-selfhost.sh --plan` to see the list for your server without changing anything. The installer prints the same list and asks before it starts. In short:

- Installs Docker from Docker's signed apt repository, and `curl`, `jq` and `gnupg`, if they are missing.
- Writes `/usr/local/sbin/orkio-node` (the box manager), `/usr/local/sbin/fw-boxes.sh` (keeps box networks apart) and their two systemd units, and `/etc/orkio-node.conf`.
- Adds two keys to root's `authorized_keys`. Each runs one fixed command and is accepted from one Orkio address only (`restrict,from=…,command=…`), so neither can open a shell or a tunnel:
  - `13.140.142.248` runs `orkio-node`: open, stop and remove your team's box. On a self-hosted server it refuses to copy a box's files or logs out.
  - `5.189.185.244` runs `orkio-node --deploy`: box image and box manager updates.
- If root may not sign in at all (`PermitRootLogin no`), allows root by key only (`PermitRootLogin prohibit-password`). Passwords stay off.
- If ufw is on, opens the SSH port to those two addresses only.

`sudo ./install-selfhost.sh --uninstall` takes all of it back out once your box is gone. Docker and your own files stay.

## Install

```
curl -fsSL https://github.com/orkio-si/selfhost/releases/download/<version>/selfhost.sh | sudo bash -s -- --token <install code>
```

The starter downloads the release, checks its signature and checksum, shows the plan and asks before going on. The Orkio app gives you this line with the current version and your code filled in. For a server being made, put the same line with `--yes` in its cloud-init user data.

## Verify

Do it by hand when you'd rather not pipe anything into a shell. Every step uses tools Debian and Ubuntu already have.

1. Pick a release from [Releases](https://github.com/orkio-si/selfhost/releases) and download its three files:

   ```
   V=<version>
   R=https://github.com/orkio-si/selfhost/releases/download/$V
   curl -fsSLO "$R/orkio-selfhost-$V.tar.gz" -O "$R/SHA256SUMS" -O "$R/SHA256SUMS.sig"
   ```

2. Check Orkio's signature. Compare the key line in `allowed_signers` with the one in the Orkio app and at https://orkio.si/keys first: the three should match.

   ```
   curl -fsSLO "https://raw.githubusercontent.com/orkio-si/selfhost/$V/allowed_signers"
   ssh-keygen -Y verify -f allowed_signers -I release@orkio.si -n orkio-selfhost -s SHA256SUMS.sig < SHA256SUMS
   sha256sum -c --ignore-missing SHA256SUMS
   ```

3. Optional, with the GitHub CLI: check that GitHub built the tarball from this repository's tagged source.

   ```
   gh attestation verify "orkio-selfhost-$V.tar.gz" --repo orkio-si/selfhost
   ```

4. Read the plan, then install:

   ```
   tar -xzf "orkio-selfhost-$V.tar.gz" && cd "orkio-selfhost-$V"
   sudo ./install-selfhost.sh --plan
   sudo ./install-selfhost.sh --token <install code>
   ```

## Updates

Orkio sends box image and box manager updates through the second key above. Today those updates are not yet checked against the release key on your server; that check is the next change to this repository. Until then, the installer and each release are what you can verify.

## Security

Report a vulnerability through https://orkio.si/contact and say it is about security. Please don't open a public issue for it.

#!/usr/bin/env bash
# Orkio self-host v1.1.0: downloads Orkio's signed release from GitHub, checks it, then installs.
#
#   curl -fsSL https://github.com/orkio-si/selfhost/releases/download/v1.1.0/selfhost.sh | sudo bash
#   curl -fsSL https://github.com/orkio-si/selfhost/releases/download/v1.1.0/selfhost.sh | sudo bash -s -- --token <code>
#
# Without --token the installer asks for your install code on the terminal.
#
# It checks SHA256SUMS against Orkio's release key below (ssh-keygen -Y verify) and the tarball against
# SHA256SUMS, shows every change it will make, and asks before making them. To do each step by hand
# instead: https://github.com/orkio-si/selfhost#verify
set -euo pipefail
VERSION=v1.1.0
RELEASE=https://github.com/orkio-si/selfhost/releases/download/$VERSION
# Orkio's release key; the same line is at https://orkio.si/keys and in the Orkio app.
SIGNER='release@orkio.si namespaces="orkio-selfhost" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIE+vEsK/x19fk4l82Mhb/tHq8m0K5Iailmmb6k+rNVYg'
dir=""

# All of it is read before anything runs: under `curl | bash` a command reading stdin would otherwise eat
# the rest of this script.
main() {
  [ "$(id -u)" = 0 ] || { echo "Orkio: run this as root (sudo)." >&2; exit 1; }
  for tool in curl ssh-keygen sha256sum tar; do
    command -v "$tool" > /dev/null || { echo "Orkio: $tool is needed." >&2; exit 1; }
  done
  dir=$(mktemp -d)
  trap 'rm -rf "$dir"' EXIT
  cd "$dir"
  for file in "orkio-selfhost-$VERSION.tar.gz" SHA256SUMS SHA256SUMS.sig; do
    curl -fsSL --proto '=https' --tlsv1.2 "$RELEASE/$file" -o "$file" ||
      { echo "Orkio: couldn't download $file; check the server's internet access." >&2; exit 1; }
  done
  printf '%s\n' "$SIGNER" > allowed_signers
  ssh-keygen -Y verify -f allowed_signers -I release@orkio.si -n orkio-selfhost -s SHA256SUMS.sig \
    < SHA256SUMS > /dev/null 2>&1 ||
    { echo "Orkio: the release isn't signed by Orkio's key; nothing was installed." >&2; exit 1; }
  grep -E "  orkio-selfhost-$VERSION\.tar\.gz\$" SHA256SUMS | sha256sum -c --quiet - ||
    { echo "Orkio: the download doesn't match the signed checksum; nothing was installed." >&2; exit 1; }
  echo "Orkio self-host $VERSION: Orkio's signature and the checksum are verified."
  tar -xzf "orkio-selfhost-$VERSION.tar.gz"
  bash "orkio-selfhost-$VERSION/install-selfhost.sh" "$@" < /dev/null
}

main "$@"

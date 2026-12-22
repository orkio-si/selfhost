#!/usr/bin/env bash
# install-selfhost.sh: connects your own server to your Orkio team as its self-host server (run as root,
# on that server).
#
#   ./install-selfhost.sh [--token <install code>] [--capacity <MB>] [--subnet 172.20] [--dns-allow "10.0.0.2 …"]
#                         [--no-welcome] [--yes]
#   ./install-selfhost.sh --plan          lists what it would change on this server and touches nothing
#   ./install-selfhost.sh --uninstall
#
# Before installing it shows the same list and, when there is a terminal, asks first (it does not ask
# with --yes or without a terminal, as in cloud-init). Without --token it asks for the install code on
# the terminal; leave it empty to install now and connect later with `sudo orkio connect`.
#
# The starter (selfhost.sh) downloads the signed release that carries this file, orkio-node and
# fw-boxes.sh, verifies it, and runs this. What it does:
#   1. Installs Docker (from Docker's signed apt repository, with the compose plugin), jq and curl when
#      they are missing.
#   2. Installs orkio-node, fw-boxes.sh and two systemd units (the firewall before and after Docker), the
#      `orkio` command, Orkio's release key (/etc/orkio, so later box manager updates are accepted only
#      when signed) and, unless --no-welcome, the welcome screen shown at sign-in.
#   3. Writes /etc/orkio-node.conf: capacity (the server's memory less 1 GB when not given), Orkio's box
#      access key, the subnet pool, SELFHOST=1 (Orkio's key manages the box but cannot pull its contents
#      out with backup/logs).
#   4. Adds two restricted keys to root's authorized_keys: Orkio's provisioning service (box verbs) and
#      Orkio's deploy server (box image and orkio-node updates only). Both carry a forced command and a
#      source address; neither can open a shell or a tunnel. If root cannot sign in at all
#      (PermitRootLogin no), root is allowed by key only.
#   5. Tells Orkio about the server with the install code (POST /api/orkio/selfhost/enroll): Orkio takes
#      the address from the connection itself, connects back with the host key to check it, and records
#      the server. The box image arrives within a minute and the box opens by itself.
#
# Requirements: Debian 12 / Ubuntu 22.04+, a fixed public IPv4, port 22 (or sshd's) open to Orkio's two
# addresses below.
set -euo pipefail

# Orkio's addresses and the public halves of its keys. This file changes when they do.
# HUB_KEY: Orkio's provisioning service. DEPLOY_KEY: Orkio's deploy server (it sends the box image and
# orkio-node updates with this key).
HUB_URL=https://hub.orkio.si
HUB_IP=13.140.142.248
HUB_KEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO6nyrNwbnRF00+27gMdlkK137BJOl7r900JXlrs2Y75 orkio-provisioner@hub"
DEPLOY_IP=5.189.185.244
DEPLOY_KEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPL/7UkbhnQWmIwsq/jS9++mgHdfkaDZG+GJmv05pI+4 orkio-selfhost-deploy"
SSHD_DROPIN=/etc/ssh/sshd_config.d/60-orkio.conf

# Colour only on a terminal; NO_COLOR and a dumb terminal turn it off.
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
  BOLD=$'\033[1m'; DIM=$'\033[2m'; RESET=$'\033[0m'; ACCENT=$'\033[38;5;27m'; OK=$'\033[38;5;78m'; BAD=$'\033[38;5;203m'
else
  BOLD=""; DIM=""; RESET=""; ACCENT=""; OK=""; BAD=""
fi
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
  *UTF-8* | *utf8* | *UTF8* | *utf-8*) MARK="◉"; TICK="✓" ;;
  *) MARK="(o)"; TICK="ok" ;;
esac
say() { printf '  %s%s%s %s%s%s\n' "$ACCENT" "$MARK" "$RESET" "$BOLD" "$*" "$RESET"; }
done_step() { printf '  %s%s%s %s\n' "$OK" "$TICK" "$RESET" "$*"; }
die() { printf '%sOrkio:%s %s\n' "$BAD" "$RESET" "$*" >&2; exit 1; }
# A step that fails without its own message still says where (set -e would stop silently).
trap 'printf "Orkio: setup stopped at line %s (%s). Send this line to Orkio.\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

token="" capacity="" subnet=172.20 dns_allow="" uninstall=0 plan=0 yes=0 welcome=1
while [ $# -gt 0 ]; do
  case "$1" in
    --token) token=${2:?}; shift 2 ;;
    --capacity) capacity=${2:?}; shift 2 ;;
    --subnet) subnet=${2:?}; shift 2 ;;
    --dns-allow) dns_allow=${2:-}; shift 2 ;;
    --uninstall) uninstall=1; shift ;;
    --plan) plan=1; shift ;;
    --yes) yes=1; shift ;;
    --no-welcome) welcome=0; shift ;;
    *) die "unknown option: $1" ;;
  esac
done
[ "$(id -u)" = 0 ] || die "run this as root (sudo)."

# --- Leaving: the boxes must be gone first (Orkio removes them when you end self-host in the panel) ---
if [ "$uninstall" = 1 ]; then
  if [ -d /opt/orkio-boxes ] && [ -n "$(ls -A /opt/orkio-boxes 2>/dev/null)" ]; then
    die "boxes still exist in /opt/orkio-boxes. End self-host in the Orkio panel first; Orkio removes them."
  fi
  systemctl disable --now fw-boxes.service fw-boxes-post.service orkio-node-boot.service >/dev/null 2>&1 || true
  [ -x /usr/local/sbin/fw-boxes.sh ] && /usr/local/sbin/fw-boxes.sh off >/dev/null 2>&1 || true
  for ipt in iptables ip6tables; do
    while $ipt -D INPUT -j ORKIO-NODE-HOST 2>/dev/null; do :; done
    $ipt -F ORKIO-NODE-HOST 2>/dev/null || true; $ipt -X ORKIO-NODE-HOST 2>/dev/null || true
  done
  rm -f /etc/systemd/system/fw-boxes.service /etc/systemd/system/fw-boxes-post.service \
    /etc/systemd/system/orkio-node-boot.service \
    /usr/local/sbin/orkio-node /usr/local/sbin/fw-boxes.sh /etc/orkio-node.conf "$SSHD_DROPIN" \
    /usr/local/bin/orkio /etc/profile.d/orkio-welcome.sh
  rm -rf /etc/orkio
  systemctl daemon-reload
  if [ -f /root/.ssh/authorized_keys ]; then
    cp -a /root/.ssh/authorized_keys "/root/.ssh/authorized_keys.bak-$(date +%Y%m%d-%H%M%S)"
    grep -v 'command="/usr/local/sbin/orkio-node' /root/.ssh/authorized_keys > /root/.ssh/authorized_keys.tmp || true
    chmod 600 /root/.ssh/authorized_keys.tmp && mv /root/.ssh/authorized_keys.tmp /root/.ssh/authorized_keys
  fi
  # Our own backups of authorized_keys (taken as keys were added or removed) carry Orkio's keys too.
  for f in /root/.ssh/authorized_keys.bak-*; do
    [ -f "$f" ] && sed -i '/command="\/usr\/local\/sbin\/orkio-node/d' "$f"
  done
  # The box images, the empty boxes folder and the log go with it.
  if command -v docker >/dev/null; then
    docker images --format '{{.Repository}}:{{.Tag}}' orkio-box 2>/dev/null |
      while read -r image; do docker image rm "$image" >/dev/null 2>&1 || true; done || true
  fi
  rmdir /opt/orkio-boxes 2>/dev/null || true
  rm -f /var/log/orkio-node.log /run/orkio-node.lock
  systemctl reload ssh >/dev/null 2>&1 || systemctl reload sshd >/dev/null 2>&1 || true
  if command -v ufw >/dev/null; then
    for ip in "$HUB_IP" "$DEPLOY_IP"; do
      ufw status numbered 2>/dev/null | grep -F "$ip" | grep -o "^\[ *[0-9]*\]" | tr -dc "0-9\n" | sort -rn |
        while read -r n; do [ -n "$n" ] && ufw --force delete "$n" >/dev/null; done
    done
  fi
  say "Orkio is removed from this server. Docker and your own files are left as they were."
  exit 0
fi

here=$(cd "$(dirname "$0")" && pwd)
# The release this is, from the folder the signed tarball unpacks to (orkio-selfhost-v1.2.3).
version=$(basename "$here"); version=${version#orkio-selfhost-}
[[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || version=""
has_terminal=0
if { : </dev/tty; } 2>/dev/null; then has_terminal=1; fi

printf '\n  %s%s%s %sorkio%s  %sself-host %s%s\n\n' "$ACCENT" "$MARK" "$RESET" "$BOLD" "$RESET" "$DIM" "$version" "$RESET"

# --- The install code: given, asked for, or left for later ---
if [ "$plan" != 1 ] && [ -z "$token" ]; then
  if [ "$has_terminal" = 1 ] && [ "$yes" != 1 ]; then
    printf '  Paste the install code from the Orkio app (%sConnect your server%s),\n' "$BOLD" "$RESET" >/dev/tty
    printf '  or press Enter to install now and connect later with: sudo orkio connect\n\n' >/dev/tty
    tries=0
    while :; do
      printf '  %sInstall code:%s ' "$BOLD" "$RESET" >/dev/tty
      IFS= read -r token </dev/tty || token=""
      token=${token//[[:space:]]/}
      [ -z "$token" ] && break
      [[ "$token" =~ ^[A-Za-z0-9_-]{20,128}$ ]] && break
      tries=$((tries + 1)); token=""
      [ "$tries" -lt 3 ] || die "that isn't an install code. Copy it from the Orkio app and run this again."
      printf '  That does not look like an install code; try again.\n' >/dev/tty
    done
    echo >/dev/tty
  fi
  # No terminal (cloud-init) or --yes, and no code: install now, connect later with `sudo orkio connect`.
fi
[ -z "$token" ] || [[ "$token" =~ ^[A-Za-z0-9_-]{20,128}$ ]] ||
  die "that isn't an install code: copy the command from the Orkio app (Connect your server)."

# --- Checks ---
# Box networks take /28s out of <subnet>.0.0/16: pick a 172.16–172.31 that does not overlap the server's own networks.
[[ "$subnet" =~ ^172\.(1[6-9]|2[0-9]|3[01])$ ]] || die "--subnet must be between 172.16 and 172.31."
# Read only when it is there: an older bash (macOS) ends the script without a word when `.` finds no file.
if [ -r /etc/os-release ]; then . /etc/os-release; fi
[ "$(uname -s)" = Linux ] || die "this installs on a Linux server (Debian 12 or Ubuntu 22.04 or newer), not on $(uname -s). Nothing was changed."
case "${ID:-}" in
  debian | ubuntu) ;;
  *) die "this needs Debian 12 or Ubuntu 22.04 or newer (found ${PRETTY_NAME:-an unknown system})." ;;
esac
mem_mb=$(awk '/^MemTotal:/ {print int($2 / 1024)}' /proc/meminfo)
if [ -z "$capacity" ]; then capacity=$((mem_mb - 1024)); fi
[[ "$capacity" =~ ^[0-9]+$ ]] && [ "$capacity" -ge 2048 ] ||
  die "the server needs at least 4 GB of memory (or --capacity of at least 2048 MB)."
[ "$capacity" -le "$mem_mb" ] || die "--capacity can't be more than the server's memory ($mem_mb MB)."
cpus=$(nproc)
for f in orkio-node fw-boxes.sh orkio; do [ -f "$here/$f" ] || die "$f is missing next to this script."; done

# What the server already has, read once: the plan and the steps after it use the same facts. Output is
# read, then searched: a reader that stops early (grep -q, awk exit) breaks the writer's pipe, which
# pipefail reads as a failure.
need=()
command -v curl >/dev/null || need+=(curl)
command -v jq >/dev/null || need+=(jq)
command -v gpg >/dev/null || need+=(gnupg)
docker_missing=0
{ command -v docker >/dev/null && docker compose version >/dev/null 2>&1; } || docker_missing=1
sshd_settings=$(sshd -T 2>/dev/null || true)
root_login_off=0
if grep -qx "permitrootlogin no" <<<"$sshd_settings"; then root_login_off=1; fi
ssh_port=$(awk '$1=="port"{print $2; exit}' <<<"$sshd_settings")
ssh_port=${ssh_port:-22}
ufw_active=0
if command -v ufw >/dev/null && grep -q "^Status: active" <<<"$(ufw status 2>/dev/null || true)"; then
  ufw_active=1
fi

# Every change, listed before any is made: what a security review reads (--plan prints it and stops).
show_plan() {
  echo "Orkio will make these changes on this server:"
  if [ ${#need[@]} -gt 0 ]; then echo "  - Install from your apt sources: ${need[*]}"; fi
  if [ "$docker_missing" = 1 ]; then
    echo "  - Install Docker (docker-ce, containerd.io, compose plugin) from Docker's signed apt repository"
    echo "    (adds /etc/apt/keyrings/docker.gpg and /etc/apt/sources.list.d/docker.list)"
  fi
  echo "  - Write /usr/local/sbin/orkio-node (box manager) and /usr/local/sbin/fw-boxes.sh (box firewall)"
  echo "  - Write /usr/local/bin/orkio (the orkio command: status, apps, logs; it only reads)"
  if [ -f "$here/allowed_signers" ]; then
    echo "  - Write /etc/orkio (Orkio's release key: box manager updates are accepted only when signed with it)"
  fi
  if [ "$welcome" = 1 ]; then
    echo "  - Write /etc/profile.d/orkio-welcome.sh (a welcome screen for interactive sign-ins; --no-welcome skips it)"
  fi
  echo "  - Add and start fw-boxes.service and fw-boxes-post.service (keep box networks apart)"
  echo "  - Add orkio-node-boot.service: before Docker, mounts each box's disk image (a file under"
  echo "    /opt/orkio-boxes) and closes this server's own addresses to the boxes"
  echo "  - Write /etc/orkio-node.conf: $capacity MB for boxes, box networks in $subnet.0.0/16, boxes in /opt/orkio-boxes"
  echo "  - Add two keys to root's authorized_keys. Each runs one fixed command and is accepted from one address:"
  echo "      restrict,from=\"$HUB_IP\",command=\"/usr/local/sbin/orkio-node\" $HUB_KEY"
  echo "      restrict,from=\"$DEPLOY_IP\",command=\"/usr/local/sbin/orkio-node --deploy\" $DEPLOY_KEY"
  echo "    The first opens, stops and removes your team's box; the second brings box image and box manager updates."
  if [ "$root_login_off" = 1 ]; then
    echo "  - Write $SSHD_DROPIN: PermitRootLogin prohibit-password (root by key only, never a password)"
  fi
  if [ "$ufw_active" = 1 ]; then echo "  - ufw: allow TCP port $ssh_port from $HUB_IP and $DEPLOY_IP"; fi
  if [ -n "$token" ]; then
    echo "  - Tell Orkio this server's address, SSH host key, port $ssh_port, $capacity MB and $cpus CPUs"
    echo "  - If you left the search for Paseo data on where you got this command: once your team's box is open,"
    echo "    look for a .paseo folder in this server's home folders and tell your team's owner and admins whose"
    echo "    they are, how many chats, projects and schedules they hold and their size. Nothing is copied until"
    echo "    one of them asks for it in the app."
  else
    echo "  - Not connected to Orkio yet: that happens when you run sudo orkio connect"
  fi
  echo "Nothing else changes. Undo it all with: --uninstall"
}
if [ "$plan" = 1 ]; then
  show_plan
  exit 0
fi
show_plan
echo
# Asked on the terminal itself (under `curl | bash` stdin is the script); without one, as in cloud-init, it goes on.
if [ "$yes" != 1 ] && [ "$has_terminal" = 1 ]; then
  printf 'Continue? [y/N] ' >/dev/tty
  read -r reply </dev/tty || reply=""
  case "$reply" in
    y | Y | yes | YES) ;;
    *) die "nothing was changed." ;;
  esac
fi

# --- 1. Requirements ---
export DEBIAN_FRONTEND=noninteractive
# On first boot (cloud-init) unattended upgrades hold the dpkg lock: wait for it instead of failing.
apt() { apt-get -o DPkg::Lock::Timeout=600 "$@"; }
if [ ${#need[@]} -gt 0 ]; then
  say "Installing ${need[*]}…"
  apt update -q >/dev/null && apt install -y -q "${need[@]}" ca-certificates >/dev/null
fi
if [ "$docker_missing" = 1 ]; then
  say "Installing Docker from Docker's own signed apt repository…"
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL --proto '=https' --tlsv1.2 "https://download.docker.com/linux/$ID/gpg" |
    gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/$ID ${VERSION_CODENAME:?} stable" \
    > /etc/apt/sources.list.d/docker.list
  apt update -q >/dev/null
  apt install -y -q docker-ce docker-ce-cli containerd.io docker-compose-plugin >/dev/null
  systemctl enable --now docker >/dev/null
fi
docker compose version >/dev/null 2>&1 || die "Docker's compose plugin isn't working."

# --- 2. orkio-node and the firewall ---
say "Installing Orkio's box manager…"
install -m 755 -o root -g root "$here/orkio-node" /usr/local/sbin/orkio-node
install -m 755 -o root -g root "$here/fw-boxes.sh" /usr/local/sbin/fw-boxes.sh
install -m 755 -o root -g root "$here/orkio" /usr/local/bin/orkio
# Orkio's release key, from the release whose signature the starter has just checked. With it in place
# orkio-node takes a box manager update only when it is signed, and never an older release.
if [ -f "$here/allowed_signers" ]; then
  install -d -m 755 -o root -g root /etc/orkio
  install -m 644 -o root -g root "$here/allowed_signers" /etc/orkio/allowed_signers
  if [ -n "$version" ]; then printf '%s\n' "$version" > /etc/orkio/release; fi
fi
if [ "$welcome" = 1 ]; then
  cat > /etc/profile.d/orkio-welcome.sh <<'WELCOME'
# Orkio: a welcome screen for interactive sign-ins (orkio welcome). It prints only to a terminal of a
# login shell, so scp, sftp, rsync and commands run over ssh never see it. Remove this file to turn
# it off for everyone, or touch ~/.hushlogin for one account.
case $- in
  *i*)
    if [ -t 1 ] && [ -z "${ORKIO_NO_WELCOME:-}" ] && [ ! -e "$HOME/.hushlogin" ] && [ -x /usr/local/bin/orkio ]; then
      /usr/local/bin/orkio welcome 2>/dev/null || true
    fi
    ;;
esac
WELCOME
  chmod 644 /etc/profile.d/orkio-welcome.sh
fi
done_step "The box manager, the firewall and the orkio command are installed."
cat > /etc/systemd/system/fw-boxes.service <<'UNIT'
[Unit]
Description=Orkio box isolation (br-orkio*), before Docker
Before=docker.service
Wants=network-pre.target
After=network-pre.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/fw-boxes.sh apply

[Install]
WantedBy=multi-user.target docker.service
UNIT
cat > /etc/systemd/system/fw-boxes-post.service <<'UNIT'
[Unit]
Description=Orkio box isolation, applied again after Docker starts
After=docker.service fw-boxes.service
Requires=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/fw-boxes.sh apply

[Install]
WantedBy=multi-user.target
UNIT

# --- 3. Configuration ---
access=$(curl -fsS --proto '=https' "$HUB_URL/api/orkio/access-key" | jq -er .publicKey) ||
  die "couldn't reach Orkio ($HUB_URL). Check the server's internet access and try again."
if [ ! -f /etc/orkio-node.conf ]; then
  cat > /etc/orkio-node.conf <<CONF
# orkio-node configuration (self-host): capacity is the sum of the boxes' LIMITS, not what they use
CAPACITY_MB=$capacity
BOX_IMAGE=orkio-box:none
SUBNET_POOL=$subnet
BOXES_DIR=/opt/orkio-boxes
ACCESS_PUBLIC_KEY=$access
REQUIRE_RELAY_CREDENTIAL=1
# Your own server: Orkio's key manages the box but cannot pull its contents out (orkio-node refuses
# the backup and logs verbs to it; you take those yourself as local root).
SELFHOST=1
DNS_ALLOW="$dns_allow"
CONF
  chmod 600 /etc/orkio-node.conf
fi
touch /var/log/orkio-node.log && chmod 600 /var/log/orkio-node.log
systemctl daemon-reload
systemctl enable --now fw-boxes.service fw-boxes-post.service >/dev/null
# Before Docker at every boot: the boxes' disk images mounted, the host closed to the boxes.
/usr/local/sbin/orkio-node setup >/dev/null || die "the box manager's boot step failed (orkio-node setup)."

# --- 4. Orkio's two restricted keys ---
mkdir -p /root/.ssh && chmod 700 /root/.ssh
touch /root/.ssh/authorized_keys && chmod 600 /root/.ssh/authorized_keys
add_key() { # $1=source address $2=forced command $3=key
  local body; body=$(awk '{print $2}' <<<"$3")
  grep -qF "$body" /root/.ssh/authorized_keys && return 0
  cp -a /root/.ssh/authorized_keys "/root/.ssh/authorized_keys.bak-$(date +%Y%m%d-%H%M%S)"
  printf 'restrict,from="%s",command="%s" %s\n' "$1" "$2" "$3" >> /root/.ssh/authorized_keys
}
add_key "$HUB_IP" "/usr/local/sbin/orkio-node" "$HUB_KEY"
add_key "$DEPLOY_IP" "/usr/local/sbin/orkio-node --deploy" "$DEPLOY_KEY"
# Root needs to sign in by key; password sign-in is never turned on.
if [ "$root_login_off" = 1 ]; then
  mkdir -p /etc/ssh/sshd_config.d
  printf '# Orkio self-host: root signs in by key only (its keys run one fixed command each).\nPermitRootLogin prohibit-password\n' > "$SSHD_DROPIN"
  sshd -t || { rm -f "$SSHD_DROPIN"; die "couldn't allow key sign-in for root in sshd."; }
  systemctl reload ssh >/dev/null 2>&1 || systemctl reload sshd >/dev/null 2>&1 || true
fi
# With ufw on, this port is opened to Orkio's two addresses only.
if [ "$ufw_active" = 1 ]; then
  ufw allow proto tcp from "$HUB_IP" to any port "$ssh_port" >/dev/null
  ufw allow proto tcp from "$DEPLOY_IP" to any port "$ssh_port" >/dev/null
fi
host_key=$(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub 2>/dev/null) || die "this server has no ed25519 SSH host key."

# --- 5. Connecting to Orkio ---
if [ -z "$token" ]; then
  echo
  done_step "Installed. This server is not connected to your Orkio team yet."
  echo "  When you have an install code (Orkio app, Connect your server), run:"
  echo
  echo "      sudo orkio connect"
  echo
  exit 0
fi
[ -n "$host_key" ] || die "this server has no ed25519 SSH host key."
/usr/local/bin/orkio connect --token "$token" || exit 1
echo "  You can close this window. Later: orkio status, orkio apps, orkio logs, orkio help."
echo "  If something looks wrong, run: sudo orkio doctor (send Orkio what it prints)."

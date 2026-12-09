#!/bin/bash
# fw-boxes.sh: keeps Orkio boxes apart on a self-hosted server (your own server). It only touches the
# box bridges (br-orkio+).
# - A box bridge cannot connect to the host itself (sshd, Docker, your own services).
# - Boxes cannot reach each other, other bridges or private networks (your internal network included);
#   only the public internet.
# - Orkio's services (hub/relay.orkio.si, resolved when the rules are applied) on port 443 only; no
#   outbound SMTP (25).
# - When DNS sits on a private address (/etc/orkio-node.conf: DNS_ALLOW="10.0.0.2 …"), only port 53 of
#   those addresses is opened.
# - IPv6 is off on the bridges.
# fw-boxes.service runs it BEFORE Docker, fw-boxes-post.service AFTER (install-selfhost.sh sets both up).
# Usage: fw-boxes.sh [apply|off|status]
set -u
CONF=/etc/orkio-node.conf
DNS_ALLOW=""
[ -r "$CONF" ] && . "$CONF"
IF=$(ip route show default 2>/dev/null | awk '{print $5; exit}'); IF=${IF:-eth0}
CUST=br-orkio+
PRIV=10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10,169.254.0.0/16,127.0.0.0/8,0.0.0.0/8,224.0.0.0/3
SERVICES="hub.orkio.si relay.orkio.si"

swap() { # ipt, parent chain, our chain, fill function: the new chain is built, then takes the old one's place
  local ipt=$1 parent=$2 name=$3 fill=$4 tmp="$3-NEW"
  $ipt -N "$parent" 2>/dev/null || true
  $ipt -D "$parent" -j "$tmp" 2>/dev/null; $ipt -F "$tmp" 2>/dev/null; $ipt -X "$tmp" 2>/dev/null
  $ipt -N "$tmp" && $fill "$ipt" "$tmp" || { echo "$ipt $tmp could not be set up" >&2; return 1; }
  $ipt -I "$parent" 1 -j "$tmp"
  while $ipt -D "$parent" -j "$name" 2>/dev/null; do :; done
  $ipt -F "$name" 2>/dev/null; $ipt -X "$name" 2>/dev/null
  $ipt -E "$tmp" "$name"
}
service_ips() { local h; for h in $SERVICES; do getent ahostsv4 "$h" | awk '{print $1}'; done | sort -u; }

fill_in() { # bridge -> the host itself: only replies to connections the box opened
  local ipt=$1 c=$2
  $ipt -A "$c" -i "$CUST" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
  $ipt -A "$c" -i "$CUST" -j DROP
}
fill_fwd() {
  local ipt=$1 c=$2 ip
  if [ "$ipt" = ip6tables ]; then
    $ipt -A "$c" -o "$CUST" -j DROP; $ipt -A "$c" -i "$CUST" -j DROP
    return 0
  fi
  # inbound: no new connections from outside into a box
  $ipt -A "$c" -o "$CUST" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
  $ipt -A "$c" -o "$CUST" -j DROP
  $ipt -A "$c" -i "$CUST" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
  $ipt -A "$c" -i "$CUST" ! -o "$IF" -j DROP
  for ip in $DNS_ALLOW; do
    $ipt -A "$c" -i "$CUST" -d "$ip" -p udp --dport 53 -j RETURN
    $ipt -A "$c" -i "$CUST" -d "$ip" -p tcp --dport 53 -j RETURN
  done
  $ipt -A "$c" -i "$CUST" -d "$PRIV" -j DROP
  for ip in $(service_ips); do
    $ipt -A "$c" -i "$CUST" -d "$ip" -p tcp --dport 443 -j RETURN
    $ipt -A "$c" -i "$CUST" -d "$ip" -j DROP
  done
  $ipt -A "$c" -i "$CUST" -p tcp --dport 25 -j DROP
  $ipt -A "$c" -i "$CUST" -o "$IF" -j RETURN
  $ipt -A "$c" -i "$CUST" -j DROP
}
case "${1:-apply}" in
  apply)
    for ipt in iptables ip6tables; do
      swap $ipt INPUT ORKIO-BOXES-IN fill_in || exit 1
      swap $ipt DOCKER-USER ORKIO-BOXES-FWD fill_fwd || exit 1
    done ;;
  off)
    for ipt in iptables ip6tables; do
      for pair in INPUT:ORKIO-BOXES-IN DOCKER-USER:ORKIO-BOXES-FWD; do
        while $ipt -D "${pair%%:*}" -j "${pair#*:}" 2>/dev/null; do :; done
        $ipt -F "${pair#*:}" 2>/dev/null; $ipt -X "${pair#*:}" 2>/dev/null
      done
    done ;;
  status)
    for ipt in iptables ip6tables; do
      echo "== $ipt"; $ipt -L ORKIO-BOXES-IN -v -n --line-numbers; $ipt -L ORKIO-BOXES-FWD -v -n --line-numbers
    done ;;
  *) echo "usage: $0 [apply|off|status]" >&2; exit 2 ;;
esac

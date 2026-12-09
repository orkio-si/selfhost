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
# Usage: fw-boxes.sh [apply|check|off|status]   (check: reads the rules back and says whether they hold)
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

# Adds one rule to the chain being built. A rule that cannot be added marks the whole build as failed:
# a firewall with a rule missing is not put in place of the one that works.
rule() { $ipt -A "$c" "$@" || { echo "fw-boxes: $ipt could not add: $*" >&2; failed=1; }; }
fill_in() { # bridge -> the host itself: only replies to connections the box opened
  local ipt=$1 c=$2 failed=0
  rule -i "$CUST" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
  rule -i "$CUST" -j DROP
  [ "$failed" = 0 ]
}
fill_fwd() {
  local ipt=$1 c=$2 failed=0 ip
  if [ "$ipt" = ip6tables ]; then
    rule -o "$CUST" -j DROP; rule -i "$CUST" -j DROP
    [ "$failed" = 0 ]; return
  fi
  # inbound: no new connections from outside into a box
  rule -o "$CUST" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
  rule -o "$CUST" -j DROP
  rule -i "$CUST" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
  rule -i "$CUST" ! -o "$IF" -j DROP
  for ip in $DNS_ALLOW; do
    rule -i "$CUST" -d "$ip" -p udp --dport 53 -j RETURN
    rule -i "$CUST" -d "$ip" -p tcp --dport 53 -j RETURN
  done
  # One rule per private range: iptables expands the comma-separated list itself.
  rule -i "$CUST" -d "$PRIV" -j DROP
  for ip in $(service_ips); do
    rule -i "$CUST" -d "$ip" -p tcp --dport 443 -j RETURN
    rule -i "$CUST" -d "$ip" -j DROP
  done
  rule -i "$CUST" -p tcp --dport 25 -j DROP
  rule -i "$CUST" -o "$IF" -j RETURN
  rule -i "$CUST" -j DROP
  [ "$failed" = 0 ]
}
# What must be true after apply, read back from the kernel's own list rather than assumed: every
# private range has its DROP for the box bridges, and both chains are reached from their parent.
verify() {
  local range missing=0 ipt
  for range in ${PRIV//,/ }; do
    iptables -C ORKIO-BOXES-FWD -i "$CUST" -d "$range" -j DROP 2>/dev/null ||
      { echo "fw-boxes: no DROP for $range" >&2; missing=1; }
  done
  for ipt in iptables ip6tables; do
    $ipt -C INPUT -j ORKIO-BOXES-IN 2>/dev/null ||
      { echo "fw-boxes: $ipt INPUT does not go through ORKIO-BOXES-IN" >&2; missing=1; }
    $ipt -C DOCKER-USER -j ORKIO-BOXES-FWD 2>/dev/null ||
      { echo "fw-boxes: $ipt DOCKER-USER does not go through ORKIO-BOXES-FWD" >&2; missing=1; }
  done
  iptables -C ORKIO-BOXES-IN -i "$CUST" -j DROP 2>/dev/null ||
    { echo "fw-boxes: boxes are not closed to this server" >&2; missing=1; }
  [ "$missing" = 0 ]
}
case "${1:-apply}" in
  apply)
    for ipt in iptables ip6tables; do
      swap $ipt INPUT ORKIO-BOXES-IN fill_in || exit 1
      swap $ipt DOCKER-USER ORKIO-BOXES-FWD fill_fwd || exit 1
    done
    verify || { echo "fw-boxes: the rules are not all in place" >&2; exit 1; } ;;
  check)
    if verify; then echo "ok: boxes are closed to this server, to each other and to private networks"; else exit 1; fi ;;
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
  *) echo "usage: $0 [apply|check|off|status]" >&2; exit 2 ;;
esac

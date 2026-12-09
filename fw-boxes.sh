#!/bin/bash
# fw-boxes.sh — self-host sunucusunda (müşterinin kendi sunucusu) Orkio kutularının yalıtımı. Sunucu 2'deki
# fw-workers.sh'nin yalnız kutu (br-orkio+) kuralları; Paseo geliştirme köprüleri burada yok.
# - Kutu köprüleri host'un kendisine (sshd, Docker, müşterinin servisleri) bağlanamaz.
# - Kutular birbirine, diğer köprülere ve özel ağlara (müşterinin iç ağı dahil) ulaşamaz; yalnız public internet.
# - Orkio servislerine (hub/relay.orkio.si, uygulama anında çözülür) yalnız 443; dışarıya SMTP (25) yok.
# - DNS özel bir adresteyse (/etc/orkio-node.conf: DNS_ALLOW="10.0.0.2 …") yalnız o adreslerin 53'ü açılır.
# - Köprülerde IPv6 kapalı.
# fw-boxes.service Docker'dan ÖNCE, fw-boxes-post.service SONRA çalıştırır (install-selfhost.sh kurar).
# Kullanım: fw-boxes.sh [apply|off|status]
set -u
CONF=/etc/orkio-node.conf
DNS_ALLOW=""
[ -r "$CONF" ] && . "$CONF"
IF=$(ip route show default 2>/dev/null | awk '{print $5; exit}'); IF=${IF:-eth0}
CUST=br-orkio+
PRIV=10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10,169.254.0.0/16,127.0.0.0/8,0.0.0.0/8,224.0.0.0/3
SERVICES="hub.orkio.si relay.orkio.si"

swap() { # ipt, ana zincir, bizim zincir, doldurma fonksiyonu: yeni zincir kurulur, sonra eskisinin yerine geçer
  local ipt=$1 parent=$2 name=$3 fill=$4 tmp="$3-NEW"
  $ipt -N "$parent" 2>/dev/null || true
  $ipt -D "$parent" -j "$tmp" 2>/dev/null; $ipt -F "$tmp" 2>/dev/null; $ipt -X "$tmp" 2>/dev/null
  $ipt -N "$tmp" && $fill "$ipt" "$tmp" || { echo "$ipt $tmp kurulamadi" >&2; return 1; }
  $ipt -I "$parent" 1 -j "$tmp"
  while $ipt -D "$parent" -j "$name" 2>/dev/null; do :; done
  $ipt -F "$name" 2>/dev/null; $ipt -X "$name" 2>/dev/null
  $ipt -E "$tmp" "$name"
}
service_ips() { local h; for h in $SERVICES; do getent ahostsv4 "$h" | awk '{print $1}'; done | sort -u; }

fill_in() { # köprü -> host'un kendisi: yalnız kutunun açtığı bağlantıların yanıtı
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
  # gelen: dışarıdan kutulara yeni bağlantı yok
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
  *) echo "kullanim: $0 [apply|off|status]" >&2; exit 2 ;;
esac

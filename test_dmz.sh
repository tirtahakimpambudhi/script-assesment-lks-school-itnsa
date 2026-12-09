#!/usr/bin/env bash
# test_dmz.sh - Pengujian VM DMZ (tiap pengecekan: lulus=1, gagal=0, lalu dipersentasekan)
# Opsional: FW_WAN_IP=x.x.x.x ./test_dmz.sh   (untuk validasi record A itnsa.id = IP ens33 FW)
SCORE=0; TOTAL=0
G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; N=$'\e[0m'
section() { printf "\n%s== %s ==%s\n" "$Y" "$1" "$N"; }
# check "deskripsi" "perintah"  -> lulus = 1 poin, gagal = 0 poin
check() {
  TOTAL=$((TOTAL+1))
  if eval "$2" >/dev/null 2>&1; then
    SCORE=$((SCORE+1)); printf " %s[1]%s %s\n" "$G" "$N" "$1"
  else
    printf " %s[0]%s %s\n" "$R" "$N" "$1"
  fi
}
summary() {
  local pct; pct=$(awk -v s="$SCORE" -v t="$TOTAL" "BEGIN{printf \"%.2f\", (t? s*100/t : 0)}")
  printf "\n=====================================\n"
  printf " HASIL %s : %s / %s poin\n" "$1" "$SCORE" "$TOTAL"
  printf " PERSENTASE      : %s%%\n" "$pct"
  printf "=====================================\n"
}
listen_tcp() { ss -ltnH | awk "{print \$4}" | grep -Eq ":$1\$"; }
listen_udp() { ss -lunH | awk "{print \$5\" \"\$4}" | grep -Eq ":$1( |\$)"; }
[[ $EUID -eq 0 ]] || echo "PERINGATAN: jalankan sebagai root agar semua pengujian akurat."

IFACE="${IFACE:-ens33}"
FW_WAN_IP="${FW_WAN_IP:-}"
d() { dig +short +time=2 +tries=1 @127.0.0.1 "$@"; }
IP_ITNSA="$(d itnsa.id A)"
IP_DMZ="$(d dmz.itnsa.id A)"
IP_INT="$(d int.itnsa.id A)"
IP_MAIL="$(d mail.itnsa.id A)"

section "General Configuration"
check "Hostname = dmz"                         '[[ "$(hostname)" == "dmz" ]]'
check "Timezone = Asia/Jakarta"                '[[ "$(timedatectl show -p Timezone --value)" == "Asia/Jakarta" ]]'
check "IP address = 10.10.10.2/30"             'ip -4 -o addr show dev $IFACE | grep -q "10.10.10.2/30"'
check "Default gateway = 10.10.10.1"           'ip route | grep -q "^default via 10.10.10.1"'
check "Ping FW (10.10.10.1)"                   'ping -c1 -W2 10.10.10.1'
check "Ping INT (192.168.1.2) lewat FW"        'ping -c1 -W2 192.168.1.2'
check "Akses internet (8.8.8.8) lewat NAT FW"  'ping -c1 -W3 8.8.8.8'

section "DNS Server (bind9)"
check "Service named/bind9 aktif"              'systemctl is-active --quiet named || systemctl is-active --quiet bind9'
check "DNS listen port 53 (udp)"               'listen_udp 53'
check "DNS listen port 53 (tcp)"               'listen_tcp 53'
check "named-checkconf valid"                  'named-checkconf'
check "Forward zone itnsa.id ter-load"         'named-checkconf -z 2>&1 | grep -q "zone itnsa.id/IN: loaded"'
check "Reverse zone 10.10.10 ter-load"         'named-checkconf -z 2>&1 | grep -q "10.10.10.in-addr.arpa/IN: loaded"'
check "Reverse zone 192.168.1 ter-load"        'named-checkconf -z 2>&1 | grep -q "1.168.192.in-addr.arpa/IN: loaded"'

section "DNS Record (forward)"
check "itnsa.id A = IP FW (format IPv4 valid)" '[[ "$IP_ITNSA" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]'
if [[ -n "$FW_WAN_IP" ]]; then
check "itnsa.id A = $FW_WAN_IP (IP ens33 FW)"  '[[ "$IP_ITNSA" == "$FW_WAN_IP" ]]'
fi
check "www.itnsa.id CNAME -> itnsa.id"         'd www.itnsa.id CNAME | grep -qx "itnsa.id."'
check "mail.itnsa.id A = 192.168.1.2"          '[[ "$IP_MAIL" == "192.168.1.2" ]]'
check "itnsa.id MX 10 mail.itnsa.id"           'd itnsa.id MX | grep -Eq "^10 mail\.itnsa\.id\.$"'
check "int.itnsa.id A = 192.168.1.2"           '[[ "$IP_INT" == "192.168.1.2" ]]'
check "dmz.itnsa.id A = 10.10.10.2"            '[[ "$IP_DMZ" == "10.10.10.2" ]]'

section "DNS Record (reverse)"
check "PTR 10.10.10.2 -> dmz.itnsa.id"         'd -x 10.10.10.2 | grep -q "dmz.itnsa.id"'
check "PTR 192.168.1.2 -> int.itnsa.id"        'd -x 192.168.1.2 | grep -q "int.itnsa.id"'

section "Domain Reachability"
check "itnsa.id bisa di-reach (ping)"          'ping -c1 -W2 "$IP_ITNSA"'
check "www.itnsa.id bisa di-reach (ping)"      'ping -c1 -W2 "$(d www.itnsa.id A | tail -1)"'
check "dmz.itnsa.id bisa di-reach (ping)"      'ping -c1 -W2 "$IP_DMZ"'
check "int.itnsa.id bisa di-reach (ping)"      'ping -c1 -W2 "$IP_INT"'
check "mail.itnsa.id bisa di-reach (ping)"     'ping -c1 -W2 "$IP_MAIL"'
check "dmz.itnsa.id HTTP = This is DMZ"        'curl -s -m3 http://$IP_DMZ/ | grep -q "This is DMZ"'
check "itnsa.id HTTP via HAProxy FW"           'curl -s -m3 http://$IP_ITNSA/ | grep -Eq "This is (DMZ|INT)"'
check "www.itnsa.id HTTP via HAProxy FW"       'curl -s -m3 http://$(d www.itnsa.id A | tail -1)/ | grep -Eq "This is (DMZ|INT)"'
check "mail.itnsa.id port 25 terjangkau"       'timeout 3 bash -c "</dev/tcp/$IP_MAIL/25"'

section "Web Server DMZ"
check "Service apache2 aktif"                  'systemctl is-active --quiet apache2 || systemctl is-active --quiet nginx'
check "Web server listen port 80"              'listen_tcp 80'
check "Index file berisi \"This is DMZ\""      'grep -rq "This is DMZ" /var/www/html/'
check "curl localhost = This is DMZ"           'curl -s -m3 http://127.0.0.1/ | grep -q "This is DMZ"'

summary "DMZ"

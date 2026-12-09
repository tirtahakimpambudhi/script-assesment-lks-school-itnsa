#!/usr/bin/env bash
# test_fw.sh - Pengujian VM FW (tiap pengecekan: lulus=1, gagal=0, lalu dipersentasekan)
# Override interface: WAN_IF=ens33 DMZ_IF=ens34 INT_IF=ens35 ./test_fw.sh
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

WAN_IF="${WAN_IF:-ens33}"; DMZ_IF="${DMZ_IF:-ens37}"; INT_IF="${INT_IF:-ens38}"
RS="$(nft -nn list ruleset 2>/dev/null)"

# kirim 6 request ke HAProxy untuk uji round-robin
OUT="$(for i in 1 2 3 4 5 6; do curl -s -m3 http://127.0.0.1/; done)"
N_DMZ=$(grep -o "This is DMZ" <<<"$OUT" | wc -l)
N_INT=$(grep -o "This is INT" <<<"$OUT" | wc -l)

section "General Configuration"
check "Hostname = fw"                          '[[ "$(hostname)" == "fw" ]]'
check "Timezone = Asia/Jakarta"                '[[ "$(timedatectl show -p Timezone --value)" == "Asia/Jakarta" ]]'
check "Interface WAN ($WAN_IF) dapat IP DHCP"  'ip -4 -o addr show dev $WAN_IF | grep -q "inet "'
check "Interface DMZ ($DMZ_IF) = 10.10.10.1/30"   'ip -4 -o addr show dev $DMZ_IF | grep -q "10.10.10.1/30"'
check "Interface INT ($INT_IF) = 192.168.1.1/30"  'ip -4 -o addr show dev $INT_IF | grep -q "192.168.1.1/30"'
check "FW bisa ping DMZ (10.10.10.2)"          'ping -c1 -W2 10.10.10.2'
check "FW bisa ping INT (192.168.1.2)"         'ping -c1 -W2 192.168.1.2'
check "FW punya akses internet (8.8.8.8)"      'ping -c1 -W3 8.8.8.8'

section "nftables"
check "Service nftables aktif"                 'systemctl is-active --quiet nftables'
check "Service nftables enabled (persisten)"   'systemctl is-enabled --quiet nftables'
check "IPv4 forwarding aktif (runtime)"        '[[ "$(sysctl -n net.ipv4.ip_forward)" == "1" ]]'
check "IPv4 forwarding persisten"              'grep -rEqs "^\s*net\.ipv4\.ip_forward\s*=\s*1" /etc/sysctl.conf /etc/sysctl.d/'
check "NAT masquerade pada interface WAN"      'grep -Eq "oifname \"$WAN_IF\".*masquerade" <<<"$RS"'
check "Allow HTTP (tcp 80)"                    'grep -Eq "tcp dport .*\b80\b.*accept" <<<"$RS"'
check "Allow HTTPS (tcp 443)"                  'grep -Eq "tcp dport .*\b443\b.*accept" <<<"$RS"'
check "Allow DNS query (udp 53)"               'grep -Eq "udp dport 53 accept" <<<"$RS"'
check "Allow traffic INT -> DMZ"               'grep -Eq "iifname \"$INT_IF\" oifname \"$DMZ_IF\" accept" <<<"$RS"'
check "Allow traffic DMZ -> INT"               'grep -Eq "iifname \"$DMZ_IF\" oifname \"$INT_IF\" accept" <<<"$RS"'
check "Input default policy DROP (block sisanya)" 'grep -Eq "hook input priority [^;]*; policy drop" <<<"$RS"'
check "Rule tersimpan di /etc/nftables.conf"   'grep -q masquerade /etc/nftables.conf && grep -Eq "policy drop" /etc/nftables.conf'

section "HAProxy"
check "Service haproxy aktif"                  'systemctl is-active --quiet haproxy'
check "Service haproxy enabled"                'systemctl is-enabled --quiet haproxy'
check "HAProxy listen di port 80"              'listen_tcp 80'
check "Konfigurasi haproxy valid"              'haproxy -c -f /etc/haproxy/haproxy.cfg'
check "Algoritma balance roundrobin"           'grep -Eq "^\s*balance\s+roundrobin" /etc/haproxy/haproxy.cfg'
check "Backend DMZ 10.10.10.2:80 terdaftar"    'grep -Eq "server\s+\S+\s+10\.10\.10\.2:80" /etc/haproxy/haproxy.cfg'
check "Backend INT 192.168.1.2:8080 terdaftar" 'grep -Eq "server\s+\S+\s+192\.168\.1\.2:8080" /etc/haproxy/haproxy.cfg'
check "Response berisi \"This is DMZ\" dan \"This is INT\"" '[[ $N_DMZ -gt 0 && $N_INT -gt 0 ]]'
check "Beban terbagi merata (3 DMZ : 3 INT dari 6 request)" '[[ $N_DMZ -eq 3 && $N_INT -eq 3 ]]'

section "DNS (via DMZ)"
check "DNS DMZ menjawab itnsa.id"              '[[ -n "$(dig +short +time=2 +tries=1 @10.10.10.2 itnsa.id A)" ]]'

summary "FW"

#!/usr/bin/env bash
# test_int.sh - Pengujian VM INT (tiap pengecekan: lulus=1, gagal=0, lalu dipersentasekan)
# Opsional: MAIL_USER=user1 MAIL_PASS=Skills39 ./test_int.sh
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
MAIL_USER="${MAIL_USER:-user1}"
MAIL_PASS="${MAIL_PASS:-Skills39}"
SUBJ="LKS-TEST-$(date +%s)"

# ---- tes SMTP: kirim email lewat port 25 ----
smtp_cmd() { printf '%s\r\n' "$1" >&4; read -r -t5 RESP <&4; [[ "$RESP" == $2* ]]; }
smtp_send() {
  exec 4<>/dev/tcp/127.0.0.1/25 || return 1
  read -r -t5 RESP <&4; [[ "$RESP" == 220* ]] || return 1
  smtp_cmd "HELO test.itnsa.id" 250 && smtp_cmd "MAIL FROM:<tester@itnsa.id>" 250 \
    && smtp_cmd "RCPT TO:<${MAIL_USER}@itnsa.id>" 250 && smtp_cmd "DATA" 354 || { exec 4>&-; return 1; }
  printf 'Subject: %s\r\nFrom: tester@itnsa.id\r\nTo: %s@itnsa.id\r\n\r\nPesan uji LKS\r\n.\r\n' "$SUBJ" "$MAIL_USER" >&4
  read -r -t10 RESP <&4
  local rc=1; [[ "$RESP" == 250* ]] && rc=0
  printf 'QUIT\r\n' >&4; exec 4>&-
  return $rc
}
mail_delivered() {
  for i in 1 2 3 4 5 6 7 8 9 10; do
    grep -rqs "$SUBJ" "/home/$MAIL_USER/Maildir/new" "/home/$MAIL_USER/Maildir/cur" && return 0
    sleep 1
  done
  return 1
}

# ---- tes IMAP: login + cek INBOX ----
IMAP_LOGIN=1; IMAP_EXISTS=0
imap_test() {
  exec 3<>/dev/tcp/127.0.0.1/143 || return
  local line
  read -r -t5 line <&3
  [[ "$line" == "* OK"* ]] || { exec 3>&-; return; }
  printf 'a1 LOGIN %s %s\r\n' "$MAIL_USER" "$MAIL_PASS" >&3
  while read -r -t5 line <&3; do
    [[ "$line" == a1\ OK* ]] && { IMAP_LOGIN=0; break; }
    [[ "$line" == a1\ NO* || "$line" == a1\ BAD* ]] && break
  done
  if [[ $IMAP_LOGIN -eq 0 ]]; then
    printf 'a2 SELECT INBOX\r\n' >&3
    while read -r -t5 line <&3; do
      [[ "$line" =~ ^\*\ ([0-9]+)\ EXISTS ]] && IMAP_EXISTS="${BASH_REMATCH[1]}"
      [[ "$line" == a2\ * ]] && break
    done
    printf 'a3 LOGOUT\r\n' >&3
  fi
  exec 3>&-
}

SMTP_OK=1; smtp_send && SMTP_OK=0
MAIL_OK=1; [[ $SMTP_OK -eq 0 ]] && mail_delivered && MAIL_OK=0
imap_test

section "General Configuration"
check "Hostname = int"                         '[[ "$(hostname)" == "int" ]]'
check "Timezone = Asia/Jakarta"                '[[ "$(timedatectl show -p Timezone --value)" == "Asia/Jakarta" ]]'
check "IP address = 192.168.1.2/30"            'ip -4 -o addr show dev $IFACE | grep -q "192.168.1.2/30"'
check "Default gateway = 192.168.1.1"          'ip route | grep -q "^default via 192.168.1.1"'
check "Ping FW (192.168.1.1)"                  'ping -c1 -W2 192.168.1.1'
check "Ping DMZ (10.10.10.2) - INT ke DMZ diizinkan" 'ping -c1 -W2 10.10.10.2'
check "Akses internet (8.8.8.8) lewat NAT FW"  'ping -c1 -W3 8.8.8.8'
check "Resolve mail.itnsa.id via DNS DMZ"      '[[ "$(dig +short +time=2 +tries=1 @10.10.10.2 mail.itnsa.id A)" == "192.168.1.2" ]]'
check "MX itnsa.id terdaftar di DNS"           'dig +short +time=2 +tries=1 @10.10.10.2 itnsa.id MX | grep -q "mail.itnsa.id"'

section "Mail Server - Postfix (SMTP)"
check "Service postfix aktif"                  'systemctl is-active --quiet postfix'
check "Postfix listen port 25"                 'listen_tcp 25'
check "Domain mail = itnsa.id (mydomain)"      '[[ "$(postconf -h mydomain)" == "itnsa.id" ]]'
check "mydestination memuat itnsa.id"          'postconf -hx mydestination | grep -q "itnsa.id"'
check "Postfix menerima email via SMTP (250 OK)" '[[ $SMTP_OK -eq 0 ]]'
check "Email masuk ke mailbox ${MAIL_USER}@itnsa.id" '[[ $MAIL_OK -eq 0 ]]'

section "Mail Server - Dovecot (IMAP)"
check "Service dovecot aktif"                  'systemctl is-active --quiet dovecot'
check "Dovecot listen port 143 (IMAP)"         'listen_tcp 143'
check "Login IMAP ${MAIL_USER} berhasil"       '[[ $IMAP_LOGIN -eq 0 ]]'
check "Email terbaca via IMAP (INBOX >= 1)"    '[[ $IMAP_EXISTS -ge 1 ]]'

section "Web Server INT"
check "Service apache2 aktif"                  'systemctl is-active --quiet apache2 || systemctl is-active --quiet nginx'
check "Web server listen port 8080"            'listen_tcp 8080'
check "Index file berisi \"This is INT\""      'grep -rq "This is INT" /var/www/'
check "curl localhost:8080 = This is INT"      'curl -s -m3 http://127.0.0.1:8080/ | grep -q "This is INT"'
check "int.itnsa.id:8080 bisa di-reach (via DNS)" 'curl -s -m3 http://$(dig +short +time=2 +tries=1 @10.10.10.2 int.itnsa.id A):8080/ | grep -q "This is INT"'

summary "INT"

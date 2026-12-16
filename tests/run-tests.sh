#!/bin/bash
# SPDX-License-Identifier: MIT
# Tests every script of the guide on a THROWAWAY Ubuntu VM, as root. NEVER on a real server, and NOT in WSL or a container
# that shares its network with other systems: the ufw step (default deny incoming) then blocks ALL of them. It also
# changes SSH, PAM, ufw and fail2ban, and waits for the auto-undo timers (~20 minutes).
# Needs: openssh-server ufw fail2ban libpam-google-authenticator oathtool sshpass; a user "guideuser" with /root/testkey.pub
# in its authorized_keys; sshd on port 2222. The phone code is computed with oathtool from the test secret.
# Usage:  sudo bash tests/run-tests.sh
set -uo pipefail
G="$(cd "$(dirname "$0")/../scripts" && pwd)"
W=/root/guide; rm -rf "$W"; mkdir -p "$W"; cp "$G"/* "$W"/; cd "$W"
P=0; F=0
ok(){ echo "  PASS $*"; P=$((P+1)); }; bad(){ echo "  FAIL $*"; F=$((F+1)); }
chk(){ local d="$1"; shift; local o; if o=$("$@" 2>&1); then ok "$d"; else bad "$d"; echo "$o" | tail -5 | sed "s/^/      | /"; fi; }
K="-p 2222 -i /root/testkey -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10"
keylogin(){ ssh $K -o BatchMode=yes guideuser@127.0.0.1 true; }
conf=/etc/ssh/sshd_config.d/00-hardening.conf
# start clean: PAM as Ubuntu ships it, no 2FA left from an earlier run
sed -i "s/^#@include common-auth .*/@include common-auth/; /pam_google_authenticator/d" /etc/pam.d/sshd
systemctl stop "twofa-revert-*.timer" "ssh-autoundo-*.timer" 2>/dev/null; rm -f /home/guideuser/.google_authenticator
sed 's/YOURUSER/guideuser/' 00-hardening.conf > my.conf

echo "== T1 apply-with-autoundo.sh, then a login (config must stay)"
bash apply-with-autoundo.sh my.conf guideuser | sed 's/^/    /'
chk "key login as guideuser after apply" keylogin
chk "sshd -T: permitrootlogin no" sh -c "sshd -T | grep -qx 'permitrootlogin no'"
chk "sshd -T: allowusers guideuser" sh -c "sshd -T | grep -qx 'allowusers guideuser'"
chk "sshd -T: kex post-quantum only" sh -c "sshd -T | grep -qx 'kexalgorithms mlkem768x25519-sha256,sntrup761x25519-sha512'"
chk "root login refused" sh -c "! ssh $K -o BatchMode=yes root@127.0.0.1 true"
chk "password login refused" sh -c "! sshpass -p Test-only-pw-9183 ssh -p 2222 -o StrictHostKeyChecking=accept-new -o PubkeyAuthentication=no guideuser@127.0.0.1 true"
chk "negotiated kex is mlkem768x25519-sha256" sh -c "ssh -v $K -o BatchMode=yes guideuser@127.0.0.1 true 2>&1 | grep -q 'kex: algorithm: mlkem768x25519-sha256'"
chk "old kex (curve25519 only) refused" sh -c "! ssh $K -o BatchMode=yes -o KexAlgorithms=curve25519-sha256 guideuser@127.0.0.1 true"
echo "    waiting 200 s for the auto-undo check"; sleep 200
chk "T1: config kept after a login (no undo)" cmp -s my.conf "$conf"

echo "== T2 apply with NO login afterwards (must undo itself)"
sed 's/^MaxAuthTries 3/MaxAuthTries 2/' my.conf > my2.conf
bash apply-with-autoundo.sh my2.conf guideuser >/dev/null
chk "T2: new config active" cmp -s my2.conf "$conf"
echo "    waiting 200 s, no login"; sleep 200
chk "T2: old config back by itself" cmp -s my.conf "$conf"
chk "T2: ssh still answers" keylogin

echo "== T3 a broken config is refused, old one kept, nothing restarted"
{ cat my.conf; echo "NoSuchOption yes"; } > bad.conf
pid0=$(systemctl show -p MainPID --value ssh)
bash apply-with-autoundo.sh bad.conf guideuser >/dev/null 2>&1; rc=$?
[ "$rc" = 1 ] && ok "T3: exit 1" || bad "T3: exit $rc"
chk "T3: old config still in place" cmp -s my.conf "$conf"
[ "$(systemctl show -p MainPID --value ssh)" = "$pid0" ] && ok "T3: ssh not restarted" || bad "T3: ssh restarted"

echo "== T4 firewall (guide step 6)"
ufw --force reset >/dev/null; ufw default deny incoming >/dev/null; ufw default allow outgoing >/dev/null
ufw limit 22/tcp comment 'SSH rate-limited' >/dev/null; ufw limit 2222/tcp comment 'TEST port' >/dev/null
ufw --force enable >/dev/null
chk "T4: ufw active" sh -c "ufw status | grep -q 'Status: active'"
chk "T4: 22/tcp LIMIT" sh -c "ufw status | grep -qE '^22/tcp +LIMIT'"
chk "T4: login still works with ufw on" keylogin

echo "== T5 fail2ban (guide step 7, jail.local)"
cp jail.local /etc/fail2ban/jail.local; systemctl enable --now fail2ban >/dev/null 2>&1; systemctl restart fail2ban; sleep 5
chk "T5: sshd jail running" fail2ban-client status sshd
for i in 1 2 3; do ssh -p 2222 -o BatchMode=yes -o StrictHostKeyChecking=accept-new -i /etc/ssh/ssh_host_ed25519_key guideuser@127.0.0.1 true 2>/dev/null; done; sleep 3
n=$(fail2ban-regex systemd-journal 'sshd[mode=aggressive]' 2>/dev/null | sed -n 's/^Failregex: \([0-9]*\) total.*/\1/p')
[ "${n:-0}" -gt 0 ] && ok "T5: fail2ban-regex sees failed logins (Failregex $n)" || bad "T5: Failregex ${n:-none}"
fail2ban-client set sshd banip 192.0.2.10 >/dev/null; sleep 2
chk "T5: a ban becomes a ufw rule" sh -c "ufw status | grep -q 192.0.2.10"
fail2ban-client set sshd unbanip 192.0.2.10 >/dev/null; sleep 2
chk "T5: unban removes it" sh -c "! ufw status | grep -q 192.0.2.10"

echo "== T6 enable-2fa.sh, then a key + code login (2FA must stay)"
su - guideuser -c "google-authenticator -t -d -f -r 3 -R 30 -w 3 -C -Q NONE" > /root/ga.out 2>&1
SECRET=$(head -1 /home/guideuser/.google_authenticator)
[ -n "$SECRET" ] && ok "T6: google-authenticator made a secret" || bad "T6: no secret"
bash enable-2fa.sh guideuser | sed 's/^/    /'
echo "    pausing 31 s (ufw limit: max 6 new connections per 30 s)"; sleep 31
chk "T6: key alone is no longer enough" sh -c "! ssh $K -o BatchMode=yes guideuser@127.0.0.1 true"
code(){ oathtool --totp -b "$SECRET"; }
chk "T6: key + code login works" sh -c "sshpass -P 'Verification code' -p \$(oathtool --totp -b $SECRET) ssh -v $K guideuser@127.0.0.1 true"
chk "T6: wrong code refused" sh -c "! sshpass -P 'Verification code' -p 000000 ssh $K -o NumberOfPasswordPrompts=1 guideuser@127.0.0.1 true"
chk "T6: code without the key refused" sh -c "! sshpass -P 'Verification code' -p \$(oathtool --totp -b $SECRET) ssh -p 2222 -o PubkeyAuthentication=no -o StrictHostKeyChecking=accept-new guideuser@127.0.0.1 true"
echo "    waiting 320 s for the 2FA auto-undo check"; sleep 320
chk "T6: 2FA kept after the key + code login" sh -c "sshd -T | grep -qx 'authenticationmethods publickey,keyboard-interactive'"

echo "== T7 enable-2fa.sh with NO login afterwards (must switch itself off)"
cp -a /root/00-hardening.conf.pre2fa "$conf"; cp -a /root/pam-sshd.pre2fa /etc/pam.d/sshd; systemctl restart ssh
bash enable-2fa.sh guideuser >/dev/null
chk "T7: 2FA on" sh -c "sshd -T | grep -qx 'authenticationmethods publickey,keyboard-interactive'"
echo "    waiting 320 s, no login"; sleep 320
chk "T7: 2FA off again by itself" sh -c "sshd -T | grep -qx 'authenticationmethods publickey'"
chk "T7: key login works again" keylogin

echo "== T8 ssh-report.sh"
bash ssh-report.sh 1 > /root/report.out 2>&1; rc=$?
[ "$rc" = 0 ] && ok "T8: exit 0" || bad "T8: exit $rc"
for s in "CURRENT SSH SECURITY SETTINGS" "FIREWALL" "CURRENTLY BANNED" "FAIL2BAN HEALTH" "SUCCESSFUL LOGINS"; do chk "T8: section $s" grep -q "$s" /root/report.out; done
grep -E '^Failregex' /root/report.out | sed 's/^/    /'

echo "== RESULT: $P passed, $F failed"

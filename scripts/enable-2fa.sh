#!/bin/bash
# SPDX-License-Identifier: MIT
# Turn on 2-factor SSH login (key + phone code) with an AUTOMATIC UNDO.
# If no key+code login by USER succeeds within 5 minutes, everything is reverted.
#
# BEFORE running this:
#   1. sudo apt install -y libpam-google-authenticator
#   2. As YOUR USER (NOT sudo):  google-authenticator -t -d -f -r 3 -R 30 -w 3
#      -> scan the QR code with your phone app, SAVE the scratch codes
#   3. Make sure LoginGraceTime is 60 (not 20) in 00-hardening.conf
#
# Usage:  sudo bash enable-2fa.sh YOURUSER
# Then:   NEW terminal -> ssh in -> it must ask "Verification code:" -> type the phone code.
set -e
[ "$(id -u)" = 0 ] || { echo "Run with sudo:  sudo bash $0 YOURUSER"; exit 1; }
U="$1"; [ -n "$U" ] || { echo "Usage: sudo bash $0 YOURUSER"; exit 1; }
H=$(getent passwd "$U" | cut -d: -f6)
[ -s "$H/.google_authenticator" ] || { echo "STOP: run google-authenticator as $U first (scan the QR code)."; exit 1; }
F=/etc/ssh/sshd_config.d/00-hardening.conf
P=/etc/pam.d/sshd
[ -f "$F" ] || { echo "STOP: $F not found. Do the SSH hardening step first."; exit 1; }
grep -qi '^UsePAM yes' /etc/ssh/sshd_config || echo "WARNING: 'UsePAM yes' not found in /etc/ssh/sshd_config"

cp -a $F /root/00-hardening.conf.pre2fa
cp -a $P /root/pam-sshd.pre2fa

# PAM: ask for the phone code INSTEAD of the account password
sed -i 's/^@include common-auth/#@include common-auth  # disabled for 2FA (key + code)/' $P
grep -q pam_google_authenticator $P || echo 'auth required pam_google_authenticator.so' >> $P
# sshd: require key AND code
sed -i 's/^KbdInteractiveAuthentication no/KbdInteractiveAuthentication yes/' $F
sed -i 's/^AuthenticationMethods publickey$/AuthenticationMethods publickey,keyboard-interactive/' $F
grep -q '^LoginGraceTime 20' $F && sed -i 's/^LoginGraceTime 20/LoginGraceTime 60/' $F

if ! sshd -t; then
  cp -a /root/00-hardening.conf.pre2fa $F; cp -a /root/pam-sshd.pre2fa $P
  echo "CONFIG ERROR. Everything undone, nothing restarted."; exit 1
fi

T=$(date '+%Y-%m-%d %H:%M:%S')
systemd-run --unit=twofa-revert-$(date +%s) --on-active=300 --timer-property=AccuracySec=1s /bin/sh -c \
  "journalctl -u ssh --since '$T' | grep -q 'Accepted keyboard-interactive/pam for $U ' || { cp -a /root/00-hardening.conf.pre2fa $F; cp -a /root/pam-sshd.pre2fa $P; systemctl restart ssh; }" >/dev/null
systemctl restart ssh

echo
echo "=============================================================="
echo " 2FA IS ON.  KEEP THIS WINDOW OPEN."
echo " Open a NEW terminal and log in as $U."
echo " It must ask: Verification code:  -> type the code from your phone."
echo " Success within 5 minutes = 2FA stays on for good."
echo " Otherwise it switches itself OFF again automatically."
echo "=============================================================="

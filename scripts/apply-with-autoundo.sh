#!/bin/bash
# SPDX-License-Identifier: MIT
# Safely apply a new SSH hardening config with an AUTOMATIC UNDO.
# If no NEW login by USER succeeds within 3 minutes, the old config is restored.
#
# Usage:  sudo bash apply-with-autoundo.sh /path/to/new/00-hardening.conf YOURUSER
# Then:   open a NEW terminal and log in. If it works, you're done (the undo won't fire).
set -e
[ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }
NEW="$1"; USER_NAME="$2"
[ -f "$NEW" ] && [ -n "$USER_NAME" ] || { echo "Usage: sudo bash $0 NEW_CONF_FILE USERNAME"; exit 1; }
id "$USER_NAME" >/dev/null || { echo "User $USER_NAME doesn't exist."; exit 1; }

F=/etc/ssh/sshd_config.d/00-hardening.conf
BAK=/root/00-hardening.conf.bak.$(date +%s)
[ -f "$F" ] && cp -a "$F" "$BAK" || : > "$BAK"

cp "$NEW" "$F"; chmod 600 "$F"
# make sure cloud-init can't turn password login back on
sed -i 's/^PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config.d/*.conf

if ! sshd -t; then
  echo "CONFIG ERROR. Restoring the old config, nothing restarted."
  if [ -s "$BAK" ]; then cp -a "$BAK" "$F"; else rm -f "$F"; fi
  exit 1
fi

T=$(date '+%Y-%m-%d %H:%M:%S')
systemd-run --unit=ssh-autoundo-$(date +%s) --on-active=180 --timer-property=AccuracySec=1s /bin/sh -c \
  "journalctl -u ssh --since '$T' | grep -q 'Accepted .* for $USER_NAME ' || { if [ -s '$BAK' ]; then cp -a '$BAK' '$F'; else rm -f '$F'; fi; systemctl restart ssh; }" >/dev/null
systemctl restart ssh

echo "=================================================================="
echo " New SSH config is ACTIVE. Backup: $BAK"
echo " Open a NEW terminal and log in as $USER_NAME within 3 MINUTES."
echo " No successful login in 3 minutes = the old config comes back by itself."
echo "=================================================================="

#!/bin/bash
# SPDX-License-Identifier: MIT
# Security report: bans, attackers, guessed usernames, current SSH settings, disk use.
# Usage:  sudo bash ssh-report.sh [DAYS]      (default: 7 days)
D="${1:-7}"
[ "$(id -u)" = 0 ] || { echo "Run with sudo."; exit 1; }

echo "===== CURRENT SSH SECURITY SETTINGS ====="
sshd -T | grep -Ei '^(authenticationmethods|permitrootlogin|passwordauthentication|allowusers|kexalgorithms|logingracetime|maxauthtries) '
echo
echo "===== FIREWALL ====="
ufw status | head -10
echo
echo "===== CURRENTLY BANNED (fail2ban) ====="
fail2ban-client status sshd
echo
echo "===== FAIL2BAN HEALTH ====="
echo "fail2ban log starts at: $(head -1 /var/log/fail2ban.log 2>/dev/null | cut -c1-19)"
echo "(attempts from before that time, or more than 10 min apart, never cause a ban)"
fail2ban-regex systemd-journal 'sshd[mode=aggressive]' 2>/dev/null | grep -E '^Failregex|^Lines'
echo "(Failregex N above 0 = fail2ban recognises failed logins = working. No bans = just quiet.)"
echo
echo "===== BAN HISTORY (last 20) ====="
grep -h ' Ban ' /var/log/fail2ban.log* 2>/dev/null | tail -20
echo
echo "===== TOP ATTACKER IPs, last $D days (count + IP; your OWN IP shows up here too) ====="
journalctl -u ssh --since "-$D days" --no-pager \
  | grep -Ei 'invalid user|failed|preauth|no matching' \
  | grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}' | sort | uniq -c | sort -rn | head -20
echo
echo "===== USERNAMES ATTACKERS TRIED ====="
journalctl -u ssh --since "-$D days" --no-pager | grep -oE 'invalid user [^ ]+' | sort | uniq -c | sort -rn | head -15
echo
echo "===== SUCCESSFUL LOGINS ====="
journalctl -u ssh --since "-$D days" --no-pager | grep -E 'Accepted (publickey|keyboard-interactive)' | tail -10
echo
echo "===== DISK USE (for backup planning) ====="
df -h /
du -sh /etc /home /root /var/www /var/lib/mysql /var/lib/postgresql 2>/dev/null
exit 0   # a missing folder above is normal, not an error

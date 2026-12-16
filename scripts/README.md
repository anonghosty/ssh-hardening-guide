# Scripts for SSH-HARDENING-GUIDE.md

| File                      | Goes where / how to use                                            | Guide step |
|---------------------------|--------------------------------------------------------------------|------------|
| `00-hardening.conf`       | `/etc/ssh/sshd_config.d/00-hardening.conf` (edit YOURUSER + KexAlgorithms first) | 5 |
| `apply-with-autoundo.sh`  | `sudo bash apply-with-autoundo.sh 00-hardening.conf YOURUSER`: applies the config, auto-undoes in 3 min if you can't log in | 5 |
| `jail.local`              | `/etc/fail2ban/jail.local`                                         | 7 |
| `enable-2fa.sh`           | `sudo bash enable-2fa.sh YOURUSER`: turns on key + phone code, auto-undoes in 5 min if it fails | 9 |
| `ssh-report.sh`           | `sudo bash ssh-report.sh 7`: bans, fail2ban health check, attacker IPs, guessed usernames, settings, disk use | 10 / everyday |

## Copying them to your server (from your PC, BEFORE 2FA is on)
```powershell
scp -r scripts myvps:~/
```
Then on the server: `cd ~/scripts` and follow the guide.

## Windows note
If you edit these on Windows, make sure they keep **LF** line endings (not CRLF), or bash shows
`$'\r': command not found`. Fix on the server with:  `sed -i 's/\r$//' ~/scripts/*`

# Ultimate SSH Hardening for a Fresh Ubuntu VPS: Step by Step
### Post-quantum encryption, key + phone 2FA, no root, firewall, fail2ban, auto-updates

This is the exact process used to lock down a real Ubuntu VPS, cleaned up so
anyone can follow it. It includes the MISTAKES we hit along the way and how to avoid them.

## Why: before you deploy anything public on a VPS
This guide is for anyone putting a service on a public VPS (for example a Looking Glass
installation open to the internet). We deployed a public demo portal on a fresh VPS, and bots
started brute-forcing its SSH login almost at once, before the site was even announced. A new
public IP address is scanned within minutes. **Do these steps BEFORE you deploy your service and
open its ports,** not after.

**End result:** logging in needs (1) your key file + (2) its passphrase + (3) a 6-digit phone code.
Only post-quantum encryption is accepted, root can't log in, passwords alone are useless,
and attackers get banned automatically.

**Ready-made scripts** are in the `scripts/` folder next to this guide (see `scripts/README.md`):
`00-hardening.conf`, `apply-with-autoundo.sh`, `jail.local`, `enable-2fa.sh`, `ssh-report.sh`.
Copy them to the server with `scp -r scripts myvps:~/` (do it BEFORE turning on 2FA).

**Tested** on a fresh Ubuntu 26.04 (OpenSSH 10.2) on 2026-12-16: every script, including each auto-undo and the
key + code login, 37 checks passed. Repeat the test on a throwaway VM with `tests/run-tests.sh` (not in WSL: there all distros share one
firewall, so the ufw step blocks every other distro too).

---------------------------------------------------------------------
## Placeholders: replace these everywhere
| Placeholder     | Meaning                                           | Example             |
|-----------------|---------------------------------------------------|---------------------|
| `SERVER`        | your server's domain name or IP                   | `vps.example.com`   |
| `YOURUSER`      | the admin username you'll create (not admin/user/test) | `jdoe_admin`   |
| `KEYNAME`       | name for your key file                            | `myvps`             |
| `myvps`         | the shortcut name you'll type (`ssh myvps`)       | `myvps`             |
| `YOUR.HOME.IP`  | your own public IP (google "what is my ip")       | `203.0.113.7`       |

Commands marked **(PC)** run on your computer. Commands marked **(SERVER)** run in the SSH session.

---------------------------------------------------------------------
## !! THE 7 GOLDEN RULES (read before starting) !!
1. **Keep one SSH session OPEN** while changing SSH settings. Test changes from a NEW window.
2. **Always run `sudo sshd -t` before restarting SSH.** If it prints an error, DON'T restart.
3. **Know your emergency door:** your VPS provider's web **VNC/Console** (usually: your VPS provider's dashboard ->
   your VPS -> Console or VNC). It works even when SSH is broken. Keep the root password saved.
4. **Never test failing logins from your own IP** once fail2ban is on: 3 failures = YOU get banned.
5. **Don't open many SSH connections quickly** once the firewall rate-limit is on
   (more than 6 in 30 seconds = blocked, and every retry extends the block).
6. **Use an auto-undo timer** for risky changes (shown below). If you lock yourself out,
   the server undoes the change by itself after a few minutes.
7. **Keep automatic security updates ON** (Step 8). Most break-ins use old, already-fixed bugs.
   Updates install by themselves, but some (like a new kernel) only take effect after a **reboot**.
   Check now and then with `ls /var/run/reboot-required` and run `sudo reboot` if it exists.

---------------------------------------------------------------------
## STEP 0: Upgrade the SSH client on your PC (for post-quantum support)

The strongest post-quantum SSH key exchange is **`mlkem768x25519-sha256`** (NIST ML-KEM + X25519).
It needs **OpenSSH 9.9 or newer on BOTH your PC and the server.**

**Windows** (the built-in OpenSSH is usually too old, e.g. 9.5):
```powershell
winget install --id Microsoft.OpenSSH.Preview -e
```
Close PowerShell, open a NEW window, then check:
```powershell
(Get-Command ssh).Source                  # should be C:\Program Files\OpenSSH\ssh.exe
ssh -V                                    # 9.9 or newer
ssh -Q kex | findstr /i "mlkem sntrup"    # must list mlkem768x25519-sha256
```

**macOS:** `brew install openssh`. **Linux:** use a recent distro (Ubuntu 25.04+/Debian 13+).
Check with `ssh -V` and `ssh -Q kex | grep mlkem`.

---------------------------------------------------------------------
## STEP 1: Create your SSH key (PC)

```powershell
ssh-keygen -t ed25519 -a 100 -C "KEYNAME"
```
- **At "Enter file in which to save the key": press Enter for the default, OR type the FULL path**
  (e.g. `C:\Users\you\.ssh\KEYNAME`).
  ⚠️ MISTAKE WE MADE: typing just a name (`KEYNAME`) saves it in your CURRENT folder,
  not in `.ssh`. If that happens, move both files into `C:\Users\you\.ssh\`.
- **Use a strong passphrase.** `-a 100` makes it much harder to brute-force if the file is stolen.
- Note: there is NO post-quantum key type in OpenSSH. Ed25519 is the strongest available.
  The post-quantum protection comes from the key EXCHANGE (Step 4), which is what protects
  against "record now, decrypt later with a quantum computer".

Load the key into the agent so you only type the passphrase once per session:
```powershell
ssh-add "$env:USERPROFILE\.ssh\KEYNAME"
```

---------------------------------------------------------------------
## STEP 2: Put your key on the server (PC)

Your provider emails you the server IP and root password. Windows has no `ssh-copy-id`, so:
```powershell
Get-Content "$env:USERPROFILE\.ssh\KEYNAME.pub" | ssh root@SERVER "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
```
⚠️ MISTAKE WE MADE: leaving out `Get-Content` (or `type`) at the start gives a PowerShell error.

(macOS/Linux: `ssh-copy-id -i ~/.ssh/KEYNAME.pub root@SERVER`)

Test that the key works. It should NOT ask for the server password:
```powershell
ssh -i "$env:USERPROFILE\.ssh\KEYNAME" root@SERVER
```

---------------------------------------------------------------------
## STEP 3: Update the server, and upgrade Ubuntu if its SSH is too old (SERVER)

```bash
apt update && apt full-upgrade -y
grep PRETTY /etc/os-release
ssh -V
ssh -Q kex | grep -E 'mlkem|sntrup'
```
- If `mlkem768x25519-sha256` is listed, great. Skip to Step 4.
- Ubuntu 24.04 has OpenSSH 9.6, which has only `sntrup761x25519-sha512@openssh.com`
  (also post-quantum, but older). To get mlkem768, upgrade to the next LTS:
```bash
reboot                 # required first if it says "System restart required"
# reconnect, then:
do-release-upgrade
```
Answers during the upgrade:
- "Continue running under SSH / extra sshd on port 1022?" -> **y** (backup way in)
- Modified config file (e.g. sshd_config)? -> **keep the local version currently installed**
- **GRUB "install devices" screen -> tick ONLY the whole disk (e.g. `/dev/sda`), NOT a partition
  (`/dev/sda2`).** Space to tick, Tab to OK, Enter. ⚠️ Getting this wrong = the server won't boot.
- Remove obsolete packages -> y. Restart services without asking -> Yes. Restart at the end -> y.

After the reboot, re-run the `ssh -V` / `ssh -Q kex` check.

---------------------------------------------------------------------
## STEP 4: Create your admin user (SERVER, as root)

```bash
adduser YOURUSER                 # set a strong password: you'll need it for sudo
usermod -aG sudo YOURUSER
install -d -m 700 -o YOURUSER -g YOURUSER /home/YOURUSER/.ssh
install -m 600 -o YOURUSER -g YOURUSER /root/.ssh/authorized_keys /home/YOURUSER/.ssh/authorized_keys
```
**Test from a NEW window (PC):**
```powershell
ssh -t -i "$env:USERPROFILE\.ssh\KEYNAME" YOURUSER@SERVER "sudo whoami"
```
It must print `root`. **Don't continue until this works.**

Create a shortcut on your PC so you can just type `ssh myvps`. Make the file
`C:\Users\you\.ssh\config` (no extension):
```
Host myvps
    HostName SERVER
    User YOURUSER
    IdentityFile ~/.ssh/KEYNAME
    IdentitiesOnly yes
    KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512
    HostKeyAlgorithms ssh-ed25519
```
(If your server only has sntrup761, see the note in Step 5 about KexAlgorithms.)

---------------------------------------------------------------------
## The AUTO-UNDO safety trick (use before every risky SSH change)

Before restarting SSH with new settings, schedule an automatic undo. Then cancel it once you've
confirmed you can still log in:
```bash
sudo cp -a /etc/ssh/sshd_config.d/00-hardening.conf /root/00-hardening.conf.bak   # backup (once the file exists)
sudo systemd-run --unit=ssh-revert --on-active=180 /bin/sh -c 'cp -a /root/00-hardening.conf.bak /etc/ssh/sshd_config.d/00-hardening.conf; systemctl restart ssh'
sudo systemctl restart ssh
# -> open a NEW window and log in. If it works:
sudo systemctl stop ssh-revert.timer
```
If you get locked out, wait 3 minutes and the old settings come back automatically.

---------------------------------------------------------------------
## STEP 5: Lock down the SSH server (SERVER)

```bash
sudo nano /etc/ssh/sshd_config.d/00-hardening.conf
```
**Why "00-":** sshd uses the FIRST value it reads for each setting, and files load in alphabetical
order. Ubuntu's `50-cloud-init.conf` often sets `PasswordAuthentication yes`. A `00-` file beats it.

Paste in (replace YOURUSER):
```
# --- Login: keys only, no root, one user ---
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitEmptyPasswords no
PubkeyAuthentication yes
AuthenticationMethods publickey
AllowUsers YOURUSER

# --- Slow down attackers ---
MaxAuthTries 3
MaxSessions 3
MaxStartups 3:50:10
LoginGraceTime 60
ClientAliveInterval 300
ClientAliveCountMax 2

# --- Turn off features you don't use ---
X11Forwarding no
AllowAgentForwarding no
AllowTcpForwarding no
PermitTunnel no
PermitUserEnvironment no
GatewayPorts no

# --- Logging ---
LogLevel VERBOSE

# --- Strongest crypto ---
HostKey /etc/ssh/ssh_host_ed25519_key
HostKeyAlgorithms ssh-ed25519
PubkeyAcceptedAlgorithms ssh-ed25519,sk-ssh-ed25519@openssh.com
KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com
```

**KexAlgorithms: use ONLY names your server lists in `ssh -Q kex`:**
- OpenSSH 9.9+ (Ubuntu 26.04 etc.): `mlkem768x25519-sha256,sntrup761x25519-sha512` (post-quantum ONLY)
- OpenSSH 9.0–9.8 (e.g. Ubuntu 24.04 = 9.6): `sntrup761x25519-sha512@openssh.com,curve25519-sha256`
  ⚠️ On 9.6, only the `@openssh.com` name exists. The short name makes `sshd -t` fail.
- If your PC's SSH is old, keep `curve25519-sha256` at the end as a fallback, or you'll be LOCKED OUT.
  Remove it only once every device you use supports mlkem768.

**LoginGraceTime:** ⚠️ MISTAKE WE MADE: we first set `20` seconds. That's too short once you
add 2FA (Step 9), because unlocking your phone and typing the code takes longer.
The connection just says "Connection closed". **Use 60.**

**Safer order:** do it in two passes. First use `PermitRootLogin prohibit-password` and leave out
`AllowUsers`. Test YOURUSER. Then switch to `PermitRootLogin no` + `AllowUsers YOURUSER`.

Also fix the cloud-init override, then check, arm the auto-undo, and restart:
```bash
sudo sed -i 's/^PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config.d/*.conf
sudo chmod 600 /etc/ssh/sshd_config.d/00-hardening.conf
sudo sshd -t && echo CONFIG OK
# (arm the auto-undo here, see above)
sudo systemctl restart ssh
```
**Test from a NEW window (PC):**
```powershell
ssh -v myvps 2>&1 | findstr /i "kex: algorithm"     # -> mlkem768x25519-sha256
```
Check the settings the server is really using:
```bash
sudo sshd -T | grep -Ei '^(permitrootlogin|passwordauthentication|kexalgorithms|allowusers|maxauthtries|logingracetime) '
```
Note: after `HostKeyAlgorithms ssh-ed25519`, your PC may see a "new" host key type the first time.
That's expected if you only ever accepted a different type before.

---------------------------------------------------------------------
## STEP 6: Firewall (SERVER)

```bash
sudo apt install -y ufw
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw limit 22/tcp comment 'SSH rate-limited'     # MUST come before enabling!
# only if you host a website:
# sudo ufw allow 80/tcp && sudo ufw allow 443/tcp
sudo ufw enable
sudo ufw status verbose
```
Test SSH from a new window immediately.

⚠️ MISTAKE WE MADE: `limit` blocks any IP making more than 6 connections in 30 seconds, and
blocked retries keep extending it. Scripts and impatient re-tries trigger it. If you get
"Connection timed out": stop trying and wait 60+ seconds.

---------------------------------------------------------------------
## STEP 7: fail2ban: auto-ban attackers (SERVER)

```bash
sudo apt install -y fail2ban
sudo nano /etc/fail2ban/jail.local
```
```
[DEFAULT]
bantime = 1h
bantime.increment = true
bantime.maxtime = 4w
findtime = 10m
maxretry = 3
banaction = ufw
# optional: never ban your own IP (only if it's static):
# ignoreip = 127.0.0.1/8 ::1 YOUR.HOME.IP

[sshd]
enabled = true
backend = systemd
mode = aggressive
```
```bash
sudo systemctl enable --now fail2ban
sudo fail2ban-client status sshd
```
`bantime.increment` = repeat attackers get longer bans, up to 4 weeks.
On our server it banned a real password-guessing bot within minutes.

⚠️ MISTAKE WE MADE: we tested "this login should fail" (root login, old encryption) from our
own PC. Those failures + one earlier = 3, so **fail2ban banned our own IP for an hour.**
Unban via the provider console: `fail2ban-client set sshd unbanip YOUR.HOME.IP`

### Is fail2ban really working? (it's normal to see NO bans)
An empty "Banned IP list" usually just means no bot failed 3 times within 10 minutes lately.
Prove the filter recognises failed logins:
```bash
sudo fail2ban-regex systemd-journal 'sshd[mode=aggressive]' | grep -E '^Failregex|^Lines'
```
`Failregex: N total` with N above 0 = it sees the failures = **working**.

Things that look like problems but AREN'T:
- **"Total failed: 0"**: the counters reset every time fail2ban restarts.
- **An IP with many attempts but no ban**: check when it tried. Attempts from before fail2ban was
  installed, or spread out more than 10 minutes apart, never trigger a ban:
  ```bash
  sudo head -1 /var/log/fail2ban.log                                # when fail2ban first started
  sudo journalctl -u ssh --since '-7 days' | grep THE.IP | head -1  # its first try
  sudo journalctl -u ssh --since '-7 days' | grep THE.IP | tail -1  # its last try
  ```
- **Your own IP at the top of the "attacker" list**: your normal logins leave "preauth" lines too.
- **`Journal matches: _SYSTEMD_UNIT=ssh.service + _COMM=sshd`**: in fail2ban `+` means OR, so this
  already covers everything SSH logs (including `sshd-session` on OpenSSH 9.8+). Don't change it.

⚠️ MISTAKE WE MADE: we saw no bans, assumed `+ _COMM=sshd` was hiding attacks, and "fixed"
`journalmatch`. It was never broken. The bot we were worried about had stopped 22 minutes
before fail2ban was installed. Run the `fail2ban-regex` check before changing anything.

---------------------------------------------------------------------
## STEP 8: Automatic security updates (SERVER)

```bash
sudo apt install -y unattended-upgrades
sudo dpkg-reconfigure -plow unattended-upgrades      # choose Yes
```
Check it's really on and working (golden rule 7):
```bash
systemctl is-enabled unattended-upgrades                      # must say: enabled
cat /etc/apt/apt.conf.d/20auto-upgrades                      # both lines must end in "1";
sudo tail -5 /var/log/unattended-upgrades/unattended-upgrades.log   # recent runs
ls /var/run/reboot-required 2>/dev/null && echo "REBOOT NEEDED: sudo reboot"
```
It does NOT reboot by itself. Reboot when `reboot-required` exists. Your SSH settings,
firewall and fail2ban all come back automatically after a reboot.

---------------------------------------------------------------------
## STEP 9: Two-factor login: key + phone code (SERVER)

**Do this LAST.** After it, every login needs a code, so scripts and automation can't log in.

Install an authenticator app on your phone (Google Authenticator, Microsoft Authenticator,
Aegis, 2FAS...). Maximize your terminal window, then:
```bash
sudo apt install -y libpam-google-authenticator
google-authenticator -t -d -f -r 3 -R 30 -w 3        # run as YOURUSER, NOT with sudo
```
- Scan the QR code (if it looks broken, zoom out with Ctrl+minus, or type the secret key by hand).
- Enter the code from your phone to confirm.
- **SAVE THE 5 EMERGENCY SCRATCH CODES.** They're your way in if you lose your phone.

Make PAM ask for the phone code INSTEAD of the account password:
```bash
sudo cp -a /etc/pam.d/sshd /root/pam-sshd.bak
sudo cp -a /etc/ssh/sshd_config.d/00-hardening.conf /root/00-hardening.conf.bak
sudo sed -i 's/^@include common-auth/#@include common-auth/' /etc/pam.d/sshd
echo 'auth required pam_google_authenticator.so' | sudo tee -a /etc/pam.d/sshd
```
Require key AND code:
```bash
sudo sed -i 's/^KbdInteractiveAuthentication no/KbdInteractiveAuthentication yes/' /etc/ssh/sshd_config.d/00-hardening.conf
sudo sed -i 's/^AuthenticationMethods publickey$/AuthenticationMethods publickey,keyboard-interactive/' /etc/ssh/sshd_config.d/00-hardening.conf
grep -n '^UsePAM' /etc/ssh/sshd_config      # must say: UsePAM yes
sudo sshd -t && echo CONFIG OK
```
Auto-undo for 2FA (it reverts unless a key+code login succeeds within 5 minutes):
```bash
T=$(date '+%Y-%m-%d %H:%M:%S')
sudo systemd-run --unit=twofa-revert --on-active=300 /bin/sh -c "journalctl -u ssh --since '$T' | grep -q 'Accepted keyboard-interactive/pam for YOURUSER' || { cp -a /root/00-hardening.conf.bak /etc/ssh/sshd_config.d/00-hardening.conf; cp -a /root/pam-sshd.bak /etc/pam.d/sshd; systemctl restart ssh; }"
sudo systemctl restart ssh
```
**Test from a NEW window within 5 minutes:** `ssh myvps` -> it asks `Verification code:` -> type it.

⚠️ MISTAKE WE MADE: the enable step silently never ran the first time, so 2FA looked "done" but
wasn't. **Always verify** (next step). Seeing `Verification code:` when you log in is the proof.

**"Wait, it doesn't ask for my password any more. Shouldn't it?"** No, that's on purpose.
Your password still protects you, just in a different place:

| To...                    | an attacker needs                                              |
|--------------------------|----------------------------------------------------------------|
| log in                   | your key file (your PC) + its passphrase + your phone code     |
| do anything as admin     | all of that + your account password (`sudo` asks every time)  |

Asking for the password at login as well would add typing, not real security. It would also
give bots a password to guess.
⚠️ Windows' ssh-agent remembers your unlocked key even after a reboot, so anyone sitting at
your unlocked PC skips the passphrase. That's why you lock your PC (Win+L), and why the phone
code and the sudo password matter.

---------------------------------------------------------------------
## STEP 10: Verify everything

**Server (one login):**
```bash
sudo sshd -T | grep -Ei '^(authenticationmethods|permitrootlogin|passwordauthentication|allowusers|kexalgorithms|logingracetime) '
grep -c pam_google_authenticator /etc/pam.d/sshd
sudo journalctl -u ssh --since '-1h' | grep -c 'Accepted keyboard-interactive/pam for YOURUSER'
sudo ufw status
sudo fail2ban-client status sshd
```
Expected:
```
authenticationmethods publickey,keyboard-interactive
permitrootlogin no
passwordauthentication no
allowusers YOURUSER
kexalgorithms mlkem768x25519-sha256,sntrup761x25519-sha512
logingracetime 60
1
1 (or more)
```
**Security scan** (run ON the server, so no extra logins count against you):
```bash
sudo apt install -y ssh-audit && ssh-audit localhost
```
Everything should be green (no "fail" or "warn").

**PC: which encryption you're getting:**
```powershell
ssh -v myvps 2>&1 | findstr /i "kex: algorithm"
```

---------------------------------------------------------------------
## STEP 11: Close the doors OUTSIDE SSH
- **Change the root password.** The provider emailed it to you, and it works on the web console:
  `sudo passwd root`
- **Turn on 2FA on your hosting account AND your email.** Whoever controls the hosting account
  controls the server (console, rebuild, password reset).
- **Your PC:** keep it updated, and lock it (Win+L) when away. Your key lives there.

---------------------------------------------------------------------
## STEP 12: Back up your keys and notes
- Key files are in `C:\Users\you\.ssh\` (hidden folder): `KEYNAME`, `KEYNAME.pub`, `config`, `known_hosts`.
- For cloud storage, use an ENCRYPTED zip (7-Zip, AES-256). Windows' built-in zip can't add a password:
```powershell
winget install --id 7zip.7zip -e
& "C:\Program Files\7-Zip\7z.exe" a -tzip -mem=AES256 -p "$env:USERPROFILE\ssh-keys-ENCRYPTED.zip" "$env:USERPROFILE\.ssh\KEYNAME" "$env:USERPROFILE\.ssh\KEYNAME.pub" "$env:USERPROFILE\.ssh\config" "$env:USERPROFILE\.ssh\known_hosts"
```
- Store separately: the key passphrase, the 2FA scratch codes, the sudo password, the root password.

**Server backups:** many budget VPS providers (especially self-managed plans) do
NOT guarantee backups. Plan your own (e.g. restic -> cloud storage) once there's data worth keeping.

---------------------------------------------------------------------
## Everyday commands
| What                              | Command                                                     |
|-----------------------------------|-------------------------------------------------------------|
| Log in                            | `ssh myvps`  (then phone code)                              |
| Who's banned right now            | `sudo fail2ban-client status sshd`                          |
| Ban history                       | `sudo grep ' Ban ' /var/log/fail2ban.log`                   |
| Is fail2ban seeing failures?      | `sudo fail2ban-regex systemd-journal 'sshd[mode=aggressive]' \| grep -E '^Failregex\|^Lines'` (N > 0 = working) |
| Top attacker IPs (7 days)         | `sudo journalctl -u ssh --since '-7 days' \| grep -Ei 'invalid user\|failed\|preauth' \| grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}' \| sort \| uniq -c \| sort -rn \| head` |
| Unban an IP (from the console)    | `sudo fail2ban-client set sshd unbanip IP`                  |
| Firewall status                   | `sudo ufw status verbose`                                   |
| Re-check SSH security             | `ssh-audit localhost`                                       |
| Reboot needed after updates?      | `ls /var/run/reboot-required` (exists = run `sudo reboot`)  |

## If you get locked out
1. Wait: the rate limit clears in ~1 minute, and a fail2ban ban in 1 hour (first offense).
2. Or use the provider's **VNC/Console**, log in as root, and fix things / unban yourself.
3. Lost your phone? Use one of the 2FA scratch codes instead of the phone code.
4. Lost your key? Log in via the console and add a new public key to
   `/home/YOURUSER/.ssh/authorized_keys`.

## Windows/PowerShell tips
- PowerShell 5.1 can mangle quotes in `ssh ... "command"`. Keep remote commands simple,
  or run them inside an interactive session.
- After installing the new OpenSSH, open a NEW PowerShell window so it uses the new version.
- Don't edit/save notes in Notepad while another program is writing to the same file:
  it overwrites the newer version.

---------------------------------------------------------------------
## Licence
The guide is under [CC BY 4.0](LICENSE-docs); the scripts in `scripts/` are under the [MIT licence](LICENSE).
Use them freely; credit is appreciated.

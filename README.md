# quadlet-dovecot

Quadlet setup for [Dovecot](https://www.dovecot.org/) — IMAP server (`docker.io/dovecot/dovecot:2.4.5`), used as a **shared drop-box for Paperless-ngx**: one account that both Thunderbird and Paperless log into. Copy a mail into it from Thunderbird, and Paperless's mail rules import it.

This project was created with the help of Claude Code and https://github.com/mkoester/quadlet-my-guidelines/blob/main/new_quadlet_with_ai_assistance.md.

## Files in this repo

| File | Description |
|---|---|
| `dovecot.container` | Quadlet container definition |
| `dovecot.env` | Default environment variables |
| `dovecot.override.env.template` | Template for local overrides (empty by default) |
| `conf.d/` | Dovecot config, mounted read-only over the image's `/etc/dovecot/conf.d` |
| `certbot-deploy-hook.sh` | Copies the renewed TLS cert to `~dovecot/ssl/` and restarts the container |
| `dovecot-backup.service` | Systemd service: backs up mail store and account file via rsync |
| `dovecot-backup.timer` | Systemd timer: triggers the backup daily |

## Configuration

`conf.d/` **replaces the image's whole `conf.d`** (a directory mount hides everything underneath it), so every file the image shipped there is either carried over or dropped on purpose:

| File | What it does |
|---|---|
| `auth.conf` | `passwd-file` passdb + userdb on `/etc/dovecot/users`. **Replaces the image default, which accepts any username** with the password from `$USER_PASSWORD`. |
| `ssl.conf` | Cert paths, `ssl = required` |
| `mail.conf` | Default mailboxes, plus the Paperless folders `Full` and `Processed` |
| `protocols.conf` | IMAP only (the image also enables submission, LMTP and sieve) |

The image's `fts.conf`, `metrics.conf` and `mail_log.conf` are dropped because a drop-box needs none of them.

`dovecot.env` sets `TZ=Europe/Berlin`. `dovecot.override.env` is intentionally empty; accounts live in `~dovecot/users`, not in env.

## Setup

```sh
# 0. Pre-checks
hostname
id dovecot                       # must not exist yet (no distro dovecot package)
sudo certbot certificates        # the *.mkde.me lineage name → CERT_NAME in certbot-deploy-hook.sh

# 1. Create service user (regular user, home in /var/lib)
sudo useradd -m -d /var/lib/dovecot -s /usr/sbin/nologin dovecot

REPO_URL=https://github.com/mkoester/quadlet-dovecot.git
REPO=~dovecot/quadlet-dovecot
```

```sh
# 2. Enable linger
sudo loginctl enable-linger dovecot

# 3. Clone this repo into the service user's home
sudo -u dovecot git clone $REPO_URL $REPO

# 4. Create quadlet and data directories
sudo -u dovecot mkdir -p ~dovecot/.config/containers/systemd
sudo -u dovecot mkdir -p ~dovecot/{mail,ssl}
sudo chmod 700 ~dovecot/ssl

# 5. Create .override.env from template
sudo -u dovecot cp $REPO/dovecot.override.env.template $REPO/dovecot.override.env

# 6. Symlink all quadlet files from the repo
sudo -u dovecot ln -s $REPO/dovecot.container ~dovecot/.config/containers/systemd/dovecot.container
sudo -u dovecot ln -s $REPO/dovecot.env ~dovecot/.config/containers/systemd/dovecot.env
sudo -u dovecot ln -s $REPO/dovecot.override.env ~dovecot/.config/containers/systemd/dovecot.override.env
```

Then [Account](#account), [TLS](#tls) and [Firewall](#firewall) below, and only then:

```sh
# 7. Reload and start
sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) systemctl --user daemon-reload
sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) systemctl --user start dovecot

# 8. Verify
sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) systemctl --user status dovecot
```

## Account

One line per user in `~dovecot/users` ([passwd-file format](https://doc.dovecot.org/latest/core/config/auth/databases/passwd_file.html)). Hash the password with the image's own `doveadm`:

```sh
sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) podman run --rm -it docker.io/dovecot/dovecot:2.4.5 doveadm pw -s ARGON2ID
# prints {ARGON2ID}$argon2id$…

sudo -u dovecot install -m 600 /dev/null ~dovecot/users
sudo -u dovecot nano ~dovecot/users
```

```
paperless:{ARGON2ID}$argon2id$…::::::allow_nets=10.10.10.0/24
```

`allow_nets` refuses the login from anywhere outside heimnetz, even with the right password. Mail lands in `~dovecot/mail/paperless/`.

Check the config parses before the first start:

```sh
sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) podman run --rm \
  -v ~dovecot/quadlet-dovecot/conf.d:/etc/dovecot/conf.d:ro,Z \
  -v ~dovecot/users:/etc/dovecot/users:ro,Z \
  docker.io/dovecot/dovecot:2.4.5 doveconf -n
```

## TLS

Clients connect to **`imap.mkde.me`**, which needs a DNS override on the router, `imap.mkde.me → <this host>`, next to the other `*.mkde.me` entries. The container serves the `*.mkde.me` wildcard from certbot. It runs rootless, so it cannot read `/etc/letsencrypt`. `certbot-deploy-hook.sh` copies the cert into `~dovecot/ssl/` (key mode `600`, owned by `dovecot`) after each renewal and restarts the container.

Install it as a root-owned **copy**. A symlink into the repo would let the `dovecot` user edit a script that root runs.

```sh
# Set CERT_NAME in the script first if `certbot certificates` shows a different lineage name
sudo install -o root -g root -m 0700 $REPO/certbot-deploy-hook.sh /etc/letsencrypt/renewal-hooks/deploy/dovecot.sh

# Seed ~dovecot/ssl/ once by hand (try-restart is a no-op while the container is not running yet)
sudo /etc/letsencrypt/renewal-hooks/deploy/dovecot.sh
```

After changing the repo's copy of the script, re-run the `install` line. `certbot renew --dry-run` skips deploy hooks, so it proves nothing about this one.

## Firewall

The port is published on all interfaces because LAN clients connect directly. Open it to heimnetz only:

```sh
sudo firewall-cmd --permanent --zone=FedoraServer \
  --add-rich-rule='rule family=ipv4 source address=10.10.10.0/24 port port=31993 protocol=tcp accept'
sudo firewall-cmd --reload
```

## Ports

| Host port | Container port | Purpose |
|-----------|---------------|---------|
| 31993 | 31993 | IMAPS |

The image's other listeners (IMAP 31143, doveadm HTTP 8080, metrics 9090) stay unpublished. `ssl = required` refuses logins on plaintext IMAP anyway.

## Volumes

| Host path | Container path | Notes |
|-----------|---------------|-------|
| `~dovecot/mail` | `/srv/vmail` | Mail store (maildir) |
| `~dovecot/quadlet-dovecot/conf.d` | `/etc/dovecot/conf.d` | Config from this repo (read-only) |
| `~dovecot/users` | `/etc/dovecot/users` | Accounts + password hashes (read-only) |
| `~dovecot/ssl` | `/etc/dovecot/ssl` | `tls.crt` / `tls.key` from the deploy hook (read-only) |

## Clients

**Thunderbird:** add an IMAP account for `paperless` on `imap.mkde.me`, port `31993`, SSL/TLS, normal password. No outgoing server is needed. To hand a mail to Paperless, **copy** it into:

- `INBOX`: the attachments are imported
- `Full`: the mail itself (as `.eml`) plus its attachments are imported

**Paperless-ngx:** under *Mail*, add the account (`imap.mkde.me`, port `31993`, SSL, user `paperless`) and two rules:

| Rule | Folder | Consumption scope | Action |
|---|---|---|---|
| Attachments | `INBOX` | Only process attachments | Move to `Processed` |
| Full mail | `Full` | Process message as .eml and attachments separately | Move to `Processed` |

## Verify

```sh
# Wrong user must be refused, the real one accepted, and all three folders listed
openssl s_client -connect imap.mkde.me:31993 -servername imap.mkde.me -quiet
#   a LOGIN nobody password        → a NO [AUTHENTICATIONFAILED]
#   b LOGIN paperless <password>   → b OK
#   c LIST "" "*"                  → INBOX, Full, Processed (+ defaults)
#   d LOGOUT

# Served cert is the wildcard, not the image's snakeoil
openssl s_client -connect imap.mkde.me:31993 -servername imap.mkde.me </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -enddate
```

## Backup

The backup rsyncs the mail store and the account file to `/var/backups/dovecot/`. A remote machine pulls via `rsync` over SSH using the shared `backupuser`. See the [general backup setup](https://github.com/mkoester/quadlet-my-guidelines#backup) for the one-time server-wide setup (group, backup user, SSH key).

Config is in git, and TLS certificates are re-issuable, so neither is backed up. Private keys should not be spread into the backup staging area anyway.

```sh
# 1. Create backup staging directory (owned by dovecot, readable by backup-readers group)
sudo mkdir -p /var/backups/dovecot
sudo chown dovecot:backup-readers /var/backups/dovecot
sudo chmod 2750 /var/backups/dovecot
sudo setfacl -R -m g:backup-readers:rX,d:g:backup-readers:rX /var/backups/dovecot

# 2. Symlink the backup service and timer from the repo
sudo -u dovecot mkdir -p ~dovecot/.config/systemd/user
sudo -u dovecot ln -s $REPO/dovecot-backup.service ~dovecot/.config/systemd/user/dovecot-backup.service
sudo -u dovecot ln -s $REPO/dovecot-backup.timer ~dovecot/.config/systemd/user/dovecot-backup.timer

# 3. Enable and start the timer
sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) systemctl --user daemon-reload
sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) systemctl --user enable --now dovecot-backup.timer
```

### On the remote (backup) machine

```sh
rsync -az backupuser@dovecot-host:/var/backups/dovecot/ /path/to/local/backup/dovecot/
```

## Updating

The image is pinned to a patch release (no `AutoUpdate`), because upstream publishes no `2.4` series tag and `:latest` could cross a minor unattended. To update, check the [Docker Hub tags](https://hub.docker.com/r/dovecot/dovecot/tags), bump `Image=` in `dovecot.container`, update the `doveadm pw` / `doveconf` lines above, then `daemon-reload` + restart.

To prune old images automatically, enable the system-wide prune timer (see [image pruning setup](https://github.com/mkoester/quadlet-my-guidelines#image-pruning) for the one-time system setup). Replace `30` with the desired retention period in days:

```sh
sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) systemctl --user enable --now podman-image-prune@30.timer
```

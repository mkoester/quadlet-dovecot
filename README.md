# quadlet-dovecot

Quadlet setup for [Dovecot](https://www.dovecot.org/) — IMAP mail server (`docker.io/dovecot/dovecot:latest`).

This project was created with the help of Claude Code and https://github.com/mkoester/quadlet-my-guidelines/blob/main/new_quadlet_with_ai_assistance.md.

## Files in this repo

| File | Description |
|---|---|
| `dovecot.container` | Quadlet container definition |
| `dovecot.env` | Default environment variables |
| `dovecot.override.env.template` | Template for local overrides (secrets, instance-specific values) |
| `dovecot-backup.service` | Systemd service: backs up mail store and config via rsync |
| `dovecot-backup.timer` | Systemd timer: triggers the backup daily |

## Setup

```sh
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
sudo -u dovecot mkdir -p ~dovecot/{mail,mail_conf.d,certbot/config}

# 5. Create .override.env from template and fill in required values
sudo -u dovecot cp $REPO/dovecot.override.env.template $REPO/dovecot.override.env
sudo -u dovecot nano $REPO/dovecot.override.env

# 6. Symlink all quadlet files from the repo
sudo -u dovecot ln -s $REPO/dovecot.container ~dovecot/.config/containers/systemd/dovecot.container
sudo -u dovecot ln -s $REPO/dovecot.env ~dovecot/.config/containers/systemd/dovecot.env
sudo -u dovecot ln -s $REPO/dovecot.override.env ~dovecot/.config/containers/systemd/dovecot.override.env

# 7. Reload and start
sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) systemctl --user daemon-reload
sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) systemctl --user start dovecot

# 8. Verify
sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) systemctl --user status dovecot
```

## Configuration

`dovecot.env` contains non-sensitive defaults:

| Variable | Default | Description |
|---|---|---|
| `TZ` | `Europe/Berlin` | Container timezone |

`dovecot.override.env` (created from the template) is intentionally empty by default — add secrets or instance-specific variables there as needed.

## Volumes

| Host path | Container path | Notes |
|-----------|---------------|-------|
| `~dovecot/mail` | `/srv/vmail` | Mail store |
| `~dovecot/mail_conf.d` | `/etc/dovecot/conf.d` | Config files (read-only) |
| `~dovecot/certbot/config` | `/etc/dovecot/certbot` | TLS certificates (read-only) |

## Ports

| Host port | Container port | Purpose |
|-----------|---------------|---------|
| 31993 | 31993 | IMAPS |
| 38080 | 8080 | Web admin |
| 39090 | 9090 | Metrics |

Dovecot is not behind a reverse proxy, so ports are bound to all interfaces.

## UID verification

The `dovecot.container` assumes UID 1000 inside the image (`UserNS=keep-id:uid=1000,gid=1000`). Verify before starting:

```sh
podman inspect docker.io/dovecot/dovecot:latest --format '{{.Config.User}}'
```

If the UID differs, update `UserNS` in `dovecot.container` accordingly.

## Backup

The backup rsyncs the mail store and config files to `/var/backups/dovecot/`. A remote machine pulls via `rsync` over SSH using the shared `backupuser`. See the [general backup setup](https://github.com/mkoester/quadlet-my-guidelines#backup) for the one-time server-wide setup (group, backup user, SSH key).

TLS certificates are not backed up — they are re-issuable via certbot, and private keys should not be spread into the backup staging area.

```sh
# 1. Create backup staging directory (owned by dovecot, readable by backup-readers group)
sudo mkdir -p /var/backups/dovecot
sudo chown dovecot:backup-readers /var/backups/dovecot
sudo chmod 2750 /var/backups/dovecot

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

## Notes

- Mail data is stored at `~dovecot/mail/` on the host.
- `AutoUpdate=registry` is enabled; activate the timer once to get automatic image updates:
  ```sh
  sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) systemctl --user enable --now podman-auto-update.timer
  ```
- To prune old images automatically, enable the system-wide prune timer (see [image pruning setup](https://github.com/mkoester/quadlet-my-guidelines#image-pruning) for the one-time system setup). Replace `30` with the desired retention period in days:
  ```sh
  sudo -u dovecot XDG_RUNTIME_DIR=/run/user/$(id -u dovecot) systemctl --user enable --now podman-image-prune@30.timer
  ```

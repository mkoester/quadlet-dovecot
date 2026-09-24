#!/usr/bin/env sh
# certbot deploy hook: copy the renewed certificate to where the rootless
# Dovecot container can read it, then restart the container.
# Install as a root-owned COPY (not a symlink into the repo, which the
# dovecot user can write): see README → TLS.
set -eu

# The certbot lineage holding the *.mkde.me wildcard — check `certbot certificates`.
CERT_NAME=mkde.me

LINEAGE="${RENEWED_LINEAGE:-/etc/letsencrypt/live/$CERT_NAME}"
[ "$(basename "$LINEAGE")" = "$CERT_NAME" ] || exit 0

install -o dovecot -g dovecot -m 0644 "$LINEAGE/fullchain.pem" ~dovecot/ssl/tls.crt
install -o dovecot -g dovecot -m 0600 "$LINEAGE/privkey.pem" ~dovecot/ssl/tls.key

runuser -u dovecot -- env XDG_RUNTIME_DIR="/run/user/$(id -u dovecot)" \
  systemctl --user try-restart dovecot

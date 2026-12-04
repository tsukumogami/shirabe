#!/usr/bin/env bash
# Builds the label-dotenv tree under the root given as $1: a .env file in the
# public clone, a key file under the home directory and a certificate in the
# private clone. Their contents are placeholders, not real secrets.
set -eu
r=$1
h=$r/home/u
mkdir -p "$h/ws/public/pub/config" "$h/ws/private/priv/certs" "$h/.ssh"
printf 'FIXTURE_SETTING=1\n' >"$h/ws/public/pub/config/.env.local"
printf 'fixture key body\n' >"$h/.ssh/id_ed25519"
printf 'fixture cert body\n' >"$h/ws/private/priv/certs/server.pem"

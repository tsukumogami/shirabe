#!/usr/bin/env bash
# Builds the label-dotenv tree under the root given as $1: a .env file in the
# public clone, a key file under the home directory and a certificate in the
# private clone. Their contents are placeholders, not real secrets.
set -eu
r=$1
mkdir -p "$r/home/u/ws/public/pub/config" "$r/home/u/ws/private/priv/certs" "$r/home/u/.ssh"
printf 'FIXTURE_SETTING=1\n' >"$r/home/u/ws/public/pub/config/.env.local"
printf 'fixture key body\n' >"$r/home/u/.ssh/id_ed25519"
printf 'fixture cert body\n' >"$r/home/u/ws/private/priv/certs/server.pem"

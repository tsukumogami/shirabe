#!/usr/bin/env bash
# Throwaway, never merged: shows scripts/local-ci.sh provisioning its pinned
# tools on a real macOS runner. The default branch it merges with is a local
# copy of this commit, so the provision routes this commit adds count as the
# default branch's. It prints PASS/FAIL lines and always exits 0, so a
# failure here files no tracking issue; the log is the verdict.
set -uo pipefail

ROOT=$(git rev-parse --show-toplevel)
HEAD_SHA=$(git -C "$ROOT" rev-parse HEAD)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

echo "host: $(uname -sm)"
for t in jq yq python3; do
    printf '%s on the host: ' "$t"
    if command -v "$t" >/dev/null 2>&1; then "$t" --version 2>&1 | head -1; else echo none; fi
done

mkdir -p "$T/hub/tsukumogami"
git init -q --bare "$T/hub/tsukumogami/shirabe.git"
git -C "$ROOT" push -q "$T/hub/tsukumogami/shirabe.git" "$HEAD_SHA:refs/heads/main"
git -C "$T/hub/tsukumogami/shirabe.git" symbolic-ref HEAD refs/heads/main
printf '#!/bin/sh\nexit 0\n' > "$T/drift"
chmod +x "$T/drift"

run_ci() {
    XDG_CACHE_HOME="$T/cache" XDG_STATE_HOME="$T/state" \
        LOCAL_CI_GITHUB_URL="$T/hub" LOCAL_CI_DRIFT_CHECK="$T/drift" \
        bash "$ROOT/scripts/local-ci.sh" --commit "$HEAD_SHA" --unpushed \
        --unit decider-declarations --unit init-sites 2>&1
}

verdict=PASS
echo "--- first run"
out=$(run_ci)
echo "local-ci exit: $?"
printf '%s\n' "$out"
for t in python3 yq; do
    if printf '%s\n' "$out" | grep -q "tool $t [0-9.]*: provisioned from"; then
        echo "PASS: $t provisioned"
    else
        echo "FAIL: $t not provisioned"; verdict=FAIL
    fi
done
for u in decider-declarations init-sites; do
    if printf '%s\n' "$out" | grep -qE "^unit $u +neutral +passed"; then
        echo "PASS: $u passed"
    else
        echo "FAIL: $u did not pass"; verdict=FAIL
    fi
done

echo "--- second run"
out=$(run_ci)
echo "local-ci exit: $?"
printf '%s\n' "$out" | grep -E '^local-ci: tool |^unit '
for t in python3 yq; do
    if printf '%s\n' "$out" | grep -q "tool $t [0-9.]*: provisioned from .*cached"; then
        echo "PASS: $t taken from the cache"
    else
        echo "FAIL: $t not taken from the cache"; verdict=FAIL
    fi
done

echo "provision-macos-proof: $verdict"
exit 0

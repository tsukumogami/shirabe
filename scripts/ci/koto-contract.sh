#!/usr/bin/env bash
# koto-contract.sh -- run the koto contract suite against its pinned releases.
#
# scripts/skill-session.sh reads koto's replies by exit code and `code`, and
# parent_state reads two of koto's refusals as "not a parent here".
# scripts/skill-session-koto-contract_test.sh runs that reading against real
# releases. The suite opens a session with each release of KOTO_RELEASES
# through skill-session.sh, which refuses a koto below shirabe's koto floor
# (scripts/assert-koto-floor.sh), so every one of them must be at or above
# it; scripts/koto-minimum-consistency_test.sh fails when one isn't.
# KOTO_PREINDEX_RELEASE is the last release before the bucket's name index:
# it writes the parent sessions through koto directly, so the floor doesn't
# apply to it.
#
# The suite needs a bucket: this script starts a MinIO server on 127.0.0.1
# with a bucket made for the run and credentials generated for it, so no
# repository secret is involved, and stops it on the way out. The server
# binds ports 9000 and 9001, which is why the list entry is `alone`.
#
# The suite skips itself (exit 87) when an input is missing, which this script
# reports as a failure, like any other non-zero exit. So before it runs,
# this script checks that each release's binary reports the release it is
# named for, printing each, and that the bucket answers a listing; and after
# it, requires one clean summary line per release of KOTO_RELEASES.
#
# Usage: KOTO_RELEASES="<release> ..." KOTO_PREINDEX_RELEASE=<release> \
#            bash scripts/ci/koto-contract.sh scripts/skill-session-koto-contract_test.sh
#
# The suite is an argument so the list entry's command names it, which is
# how scripts/check-ci-layout.sh knows the entry runs it.
#
# Read from the environment, all set by the build-and-test-hosted job:
#   KOTO_RELEASES, KOTO_PREINDEX_RELEASE  the releases, MAJOR.MINOR.PATCH
#   SHIRABE_KOTO_PINS  the directory of their binaries, <release>/koto
#   MINIO_RELEASE, MINIO_SHA256  the MinIO server release and the sha256 of
#                      its linux-amd64 binary
#
# A local run with none of these set runs the suite as it is, which says
# what it skipped. A hosted run (GITHUB_ACTIONS=true) fails without them.
#
# Requires bash 4 or later (Linux only), curl, sha256sum, openssl, the aws
# CLI, and what the suite itself needs.
#
# Exit codes:
#   0 -- one clean summary line per release; or a local run with no inputs
#   1 -- an input is missing on a hosted run, a binary is not its release,
#        MinIO or the bucket did not come up, or the suite failed or skipped
#   2 -- usage

set -euo pipefail

if [ $# -ne 1 ] || [ ! -f "$1" ]; then
    echo "usage: koto-contract.sh <the contract suite's path>" >&2
    exit 2
fi
SUITE=$1

if [ -z "${SHIRABE_KOTO_PINS:-}" ] && [ "${GITHUB_ACTIONS:-}" != true ]; then
    echo "koto-contract: no pinned releases are provisioned here (SHIRABE_KOTO_PINS); running the suite as it is"
    exec bash "$SUITE"
fi

for name in KOTO_RELEASES KOTO_PREINDEX_RELEASE SHIRABE_KOTO_PINS MINIO_RELEASE MINIO_SHA256; do
    if [ -z "${!name:-}" ]; then
        echo "koto-contract: $name is not set; nothing ran" >&2
        exit 1
    fi
done

# Each path must hold the release it is named for: the suite runs whatever a
# path holds.
for v in $KOTO_PREINDEX_RELEASE $KOTO_RELEASES; do
    bin="$SHIRABE_KOTO_PINS/$v/koto"
    if [ ! -x "$bin" ]; then
        echo "koto-contract: no koto binary at $bin" >&2
        exit 1
    fi
    got=$("$bin" version | head -1 | sed -n 's/^koto v\{0,1\}\([0-9][0-9.]*\).*$/\1/p')
    if [ "$got" != "$v" ]; then
        echo "koto-contract: $bin is ${got:-unknown}, expected $v" >&2
        exit 1
    fi
    echo "$bin is $v"
done

T=$(mktemp -d "${TMPDIR:-/tmp}/koto-contract.XXXXXX") || exit 1
MINIO_PID=""
cleanup() {
    if [ -n "$MINIO_PID" ]; then
        kill "$MINIO_PID" 2>/dev/null || true
        wait "$MINIO_PID" 2>/dev/null || true
    fi
    case "${T:-}" in */koto-contract.*) rm -rf "$T" ;; esac
}
trap cleanup EXIT

# minio/minio is archived; MINIO_RELEASE is its last release that publishes
# server binaries as release assets.
curl -fsSL -o "$T/minio" \
    "https://github.com/minio/minio/releases/download/${MINIO_RELEASE}/minio.linux-amd64.${MINIO_RELEASE}"
echo "${MINIO_SHA256}  $T/minio" | sha256sum -c -
chmod +x "$T/minio"

# Made for this run and masked; nothing outside the runner ever holds them.
CONTRACT_S3_ACCESS_KEY=$(openssl rand -hex 16)
CONTRACT_S3_SECRET_KEY=$(openssl rand -hex 16)
echo "::add-mask::$CONTRACT_S3_ACCESS_KEY"
echo "::add-mask::$CONTRACT_S3_SECRET_KEY"
export CONTRACT_S3_ACCESS_KEY CONTRACT_S3_SECRET_KEY

mkdir -p "$T/data"
MINIO_ROOT_USER="$CONTRACT_S3_ACCESS_KEY" MINIO_ROOT_PASSWORD="$CONTRACT_S3_SECRET_KEY" \
    "$T/minio" server "$T/data" --address 127.0.0.1:9000 --console-address 127.0.0.1:9001 \
    </dev/null >"$T/minio.log" 2>&1 &
MINIO_PID=$!
ready=0
for i in $(seq 1 60); do
    if curl -fsS -o /dev/null http://127.0.0.1:9000/minio/health/ready; then
        echo "MinIO answered ready after ${i} s"
        ready=1
        break
    fi
    sleep 1
done
if [ "$ready" != 1 ]; then
    echo "koto-contract: MinIO was not ready within 60 s" >&2
    cat "$T/minio.log" >&2
    exit 1
fi

# A bucket that doesn't answer fails here, before the suite could fail every
# case on it.
s3() {
    AWS_ACCESS_KEY_ID="$CONTRACT_S3_ACCESS_KEY" AWS_SECRET_ACCESS_KEY="$CONTRACT_S3_SECRET_KEY" \
        AWS_DEFAULT_REGION=us-east-1 aws --endpoint-url http://127.0.0.1:9000 s3api "$@"
}
s3 create-bucket --bucket koto-contract
s3 list-objects-v2 --bucket koto-contract

export CONTRACT_S3_ENDPOINT=http://127.0.0.1:9000
export CONTRACT_S3_BUCKET=koto-contract
export CONTRACT_KOTO_PREINDEX="$SHIRABE_KOTO_PINS/$KOTO_PREINDEX_RELEASE/koto"
count=0
for v in $KOTO_RELEASES; do
    # CONTRACT_KOTO_0_49_0 for 0.49.0: the names the suite reads.
    export "CONTRACT_KOTO_${v//./_}=$SHIRABE_KOTO_PINS/$v/koto"
    count=$((count + 1))
done

rc=0
bash "$SUITE" >"$T/contract.out" 2>&1 || rc=$?
cat "$T/contract.out"
if [ "$rc" -ne 0 ]; then
    echo "koto-contract: the suite exited $rc" >&2
    exit 1
fi

# A skip, a release that never ran, or a failed case all leave fewer clean
# summary lines than there are releases.
clean=0
for v in $KOTO_RELEASES; do
    n=$(grep -cE "^release=${v//./\\.} cases=[1-9][0-9]* failed=0\$" "$T/contract.out" || true)
    if [ "$n" -ne 1 ]; then
        echo "koto-contract: expected one clean summary line for $v, found $n:" >&2
        grep -E '^release=' "$T/contract.out" >&2 || true
        exit 1
    fi
    clean=$((clean + n))
done
total=$(grep -cE '^release=' "$T/contract.out" || true)
if [ "$total" -ne "$count" ]; then
    echo "koto-contract: expected $count summary lines, one per release of KOTO_RELEASES, found $total:" >&2
    grep -E '^release=' "$T/contract.out" >&2 || true
    exit 1
fi
echo "koto-contract: $clean clean summary lines, one per release ($KOTO_RELEASES)"

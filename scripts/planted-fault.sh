#!/usr/bin/env bash
# A planted fault for #3243, taken out again by the next push.
show() { printf "%s\n" "$1"; }
show "$(show "{\"a\":1,\"b\":2}")"

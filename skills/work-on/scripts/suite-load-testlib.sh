# shellcheck shell=bash
# suite-load-testlib.sh -- a stand-in for the machine's load and cores, so no
# suite about starting suites depends on how busy the machine is
# Part of the work-on skill
#
# Sourced by tests, never run.
#
#   suite_load_stand_in <dir>
#       Writes stand-ins for uname, sysctl, cat and getconf to <dir>, which
#       the caller puts first on PATH, and sets the load to 1.00, the system
#       to Darwin and the cores to 4. Every other use of cat reaches the real
#       one.
#   suite_load_set <load>     the 1-minute load, or `none` when it can't be read
#   suite_load_system <name>  Darwin or Linux: which way the load is read
#   suite_load_cores <n>      the number of cores, or `none`

SUITE_LOAD_DIR=""

suite_load_set() { printf '%s\n' "$1" > "$SUITE_LOAD_DIR/load.value"; }
suite_load_system() { printf '%s\n' "$1" > "$SUITE_LOAD_DIR/system.value"; }
suite_load_cores() { printf '%s\n' "$1" > "$SUITE_LOAD_DIR/cores.value"; }

suite_load_stand_in() {
    local real_cat
    real_cat=$(type -P cat)
    SUITE_LOAD_DIR=$1
    mkdir -p "$1"
    cat > "$1/uname" <<EOF
#!/bin/sh
exec $real_cat "$1/system.value"
EOF
    cat > "$1/sysctl" <<EOF
#!/bin/sh
read -r load < "$1/load.value"
[ "\$load" != none ] || exit 1
[ "\$*" = "-n vm.loadavg" ] || exit 1
echo "{ \$load 2.00 3.00 }"
EOF
    cat > "$1/cat" <<EOF
#!/bin/sh
[ "\$*" = /proc/loadavg ] || exec $real_cat "\$@"
read -r load < "$1/load.value"
[ "\$load" != none ] || exit 1
echo "\$load 2.00 3.00 1/100 4242"
EOF
    cat > "$1/getconf" <<EOF
#!/bin/sh
read -r cores < "$1/cores.value"
[ "\$cores" != none ] || exit 1
echo "\$cores"
EOF
    chmod +x "$1/uname" "$1/sysctl" "$1/cat" "$1/getconf"
    suite_load_set 1.00
    suite_load_system Darwin
    suite_load_cores 4
}

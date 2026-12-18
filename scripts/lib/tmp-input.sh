# tmp-input.sh -- read text a coordinator wrote to a file under TMPDIR, for a
# flag that takes text it didn't write (a worker's need, a person's words, an
# observation). Sourced, never run.
#
# The text goes in a file the coordinator writes with its Write tool and
# passes by path, so nothing in it ($(...), backticks, quotes, a backslash)
# passes through the coordinator's shell. The scripts that take such a file
# are report-item.sh (--message-file), need-raise.sh (--need-file),
# state-stored-set.sh (--what-file), state-decision.sh (--evidence-file and
# --accepts-file) and misbehavior.sh (--observed-file). Each reads at most the
# file's first 64 KiB; a longer file is cut there, silently.
#
# under_tmpdir <path>: 0 when the path is a regular, readable file, not a
# symlink, with one link (a hard link from elsewhere has two), and its
# directory, every link in it resolved (pwd -P), is ${TMPDIR:-/tmp} or under
# it, read the same way, TMPDIR resolving to something other than /. A ..
# that climbs out resolves out, so it is refused too; a TMPDIR that is itself
# a symlink (as /tmp is on macOS) is read through.
#
# This stops accidents, not a hostile caller: the caller sets TMPDIR and can
# point it anywhere. It keeps a coordinator from passing a path it didn't
# write for this, such as a file in the work tree or a link to one, so the
# text read is the one it wrote.
under_tmpdir() {
    local base dir links
    [ ! -L "$1" ] && [ -f "$1" ] && [ -r "$1" ] || return 1
    # The link count is `ls -l`'s second field (POSIX), the same on GNU and
    # BSD, where stat's flags differ.
    links=$(ls -ld -- "$1" 2> /dev/null | awk '{ print $2 }') || return 1
    [ "$links" = 1 ] || return 1
    base=$(cd "${TMPDIR:-/tmp}" 2> /dev/null && pwd -P) || return 1
    dir=$(cd -- "$(dirname -- "$1")" 2> /dev/null && pwd -P) || return 1
    [ -n "$base" ] && [ "$base" != / ] || return 1
    case "$dir/" in "${base%/}/"*) return 0 ;; esac
    return 1
}

# tmp_input_read <prog> <flag> <path>: print the file's first 64 KiB, final
# line breaks dropped (the command substitution the caller reads it with
# drops them), after under_tmpdir passes. A path that fails it is a usage
# error naming the flag and TMPDIR: the message on stderr, exit 64.
tmp_input_read() {
    under_tmpdir "$3" || {
        echo "$1: $2 must be a regular file with one link, not a symlink, FIFO or directory, under TMPDIR (${TMPDIR:-/tmp}, not /), where the text is written for it" >&2
        return 64
    }
    head -c 65536 -- "$3" || return 64
}

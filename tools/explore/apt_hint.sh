#!/bin/sh
# Exploration (image debian, tag trixie-slim): Pocket Distro's apt.conf.d line that has an
# interactive `apt update` say it pauses on "Reading package lists". Tries the variants
# (scoped to the apt binary or not, terminal test or not) in a terminal and in a pipe.
# usage: sudo sh tools/explore/apt_hint.sh ROOT
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=$1
L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
apt-get install -y -qq bsdutils > /dev/null 2>&1
LXRUN_QUIET=1 timeout 900 "$L" "$R" /bin/bash -c 'apt-get update -qq' > /dev/null 2>&1
tty_run() { LXRUN_QUIET=1 timeout 900 script -qec "$L $R /bin/bash -c '$1'" /dev/null 2>&1 | tr -d '\r'; }
echo "== is a terminal seen through script + lxrun?"
tty_run '[ -t 1 ] && echo STDOUT-IS-TTY; [ -t 0 ] && echo STDIN-IS-TTY; tty'
try() {  # try NAME CONFLINE
    printf '%s\n' "$2" > "$R/etc/apt/apt.conf.d/zz-hint"
    echo "== $1"
    echo "-- terminal, apt:";     tty_run 'apt update' | grep -E 'HINT|^E:' | head -n 3
    echo "-- terminal, apt-get:"; tty_run 'apt-get update' | grep -E 'HINT|^E:' | head -n 3
    echo "-- pipe, apt:"; LXRUN_QUIET=1 timeout 900 "$L" "$R" /bin/bash -c 'apt update 2>&1' | grep -E 'HINT|^E:' | head -n 3
}
try "unscoped, always"       'APT::Update::Pre-Invoke { "echo HINT-A"; };'
try "scoped, always"         'Binary::apt::APT::Update::Pre-Invoke { "echo HINT-B"; };'
try "scoped, -t 1"           'Binary::apt::APT::Update::Pre-Invoke { "[ -t 1 ] && echo HINT-C || true"; };'
try "scoped, -t 0"           'Binary::apt::APT::Update::Pre-Invoke { "[ -t 0 ] && echo HINT-D || true"; };'
try "scoped, /dev/tty"       'Binary::apt::APT::Update::Pre-Invoke { "{ echo HINT-E > /dev/tty; } 2>/dev/null || true"; };'
echo "== done"

#!/bin/sh
# sudo -u USER on lxrun's terminal (-i with LXRUN_KEYS: as in the app's tab), with a trace.
DIR="$(cd "$(dirname "$0")/../.." && pwd)"; R=$1; L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
LXRUN_QUIET=1 timeout 1200 "$L" "$R" /bin/bash -c 'dnf -y -q install sudo util-linux >/dev/null 2>&1; useradd -m dbuser' >/dev/null 2>&1
echo "== on the terminal"
LXRUN_QUIET=1 LXRUN_KEYS='tty; ls -la /dev/pts/\rsudo -u dbuser id; echo rc=$?\rsu - dbuser -c id\rexit\r' timeout 120 "$L" -i "$R" /bin/bash 2>&1 | tr -d '\r' | tail -n 20
echo "== trace of sudo on the terminal"
LXRUN_QUIET=1 LXRUN_DEBUG=2 LXRUN_KEYS='sudo -u dbuser id\rexit\r' timeout 120 "$L" -i "$R" /bin/bash > /tmp/s.log 2>&1
grep -aE '= -[0-9]+|allocate|ptmx|pts' /tmp/s.log | grep -avE '= -(11|25)$' | tail -n 40

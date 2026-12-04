#!/bin/sh
# sudo -u USER under lxrun: "unable to allocate pty: No such file or directory" on the phone
# (AlmaLinux). Runs it with and without use_pty and shows the failing syscalls.
DIR="$(cd "$(dirname "$0")/../.." && pwd)"; R=$1; L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
LXRUN_QUIET=1 timeout 1200 "$L" "$R" /bin/bash -c 'dnf -y -q install sudo util-linux >/dev/null 2>&1; useradd -m dbuser; ls -la /dev/ptmx /dev/pts 2>&1 | head; echo ---; sudo -u dbuser id; echo "rc $?"; sudo -u dbuser -s id; echo "rc $?"; su - dbuser -c id; echo "su rc $?"; runuser -u dbuser -- id; echo "runuser rc $?"' 2>&1
echo "== with a terminal (lxrun -T if it has one)"
LXRUN_QUIET=1 "$L" 2>&1 | head -n 5
echo "== failing syscalls of sudo -u dbuser id"
LXRUN_QUIET=1 timeout 600 "$L" -t "$R" /bin/bash -c 'sudo -u dbuser id' 2>&1 | grep -E '= -[0-9]+$|not impl|pty|ptmx' | grep -vE '= -(2|11)$' | tail -n 40
echo "== openat ENOENT near the end"
LXRUN_QUIET=1 timeout 600 "$L" -t "$R" /bin/bash -c 'sudo -u dbuser id' 2>&1 | grep -B2 -A1 'allocate' | head -n 20

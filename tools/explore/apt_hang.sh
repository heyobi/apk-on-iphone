#!/bin/sh
# Ubuntu: a second apt-get update (lists present) hung after the shared-futex / record-lock
# / MAP_SHARED changes. Run it twice; the second one traced (every process), and on a hang
# print each process's last lines: who waits on what.
# usage: sudo sh tools/explore/apt_hang.sh ROOT   (an Ubuntu root)
R=$1
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
echo "== first apt-get update"
LXRUN_QUIET=1 timeout 600 "$L" "$R" /bin/bash -c 'apt-get update 2>&1 | tail -n 4'
echo "rc=$?"
for i in 1 2 3; do
    echo "== apt-get update again ($i), traced"
    rm -f /tmp/apt-child.trace /tmp/apt-parent.trace
    AOI_CHILD_TRACE=/tmp/apt-child.trace LXRUN_QUIET=1 timeout -k 5 240 "$L" -t "$R" /bin/bash -c 'apt-get update 2>&1 | tail -n 4' > /tmp/apt-out.txt 2> /tmp/apt-parent.trace
    rc=$?
    echo "rc=$rc"; cat /tmp/apt-out.txt
    if [ $rc -ne 0 ]; then
        echo "== hang: parent trace, last 40 lines"
        tail -n 40 /tmp/apt-parent.trace | cut -c1-220
        for p in $(grep -ao '^\[sys [0-9]*\]' /tmp/apt-child.trace | sort -u | tr -dc '0-9
' | head -n 16); do
            echo "-- thread $p: last 15 lines"; grep -a "^\[sys $p\]" /tmp/apt-child.trace | tail -n 15 | cut -c1-220
        done
        echo "-- children's last 40 lines, all"; tail -n 40 /tmp/apt-child.trace | cut -c1-220
        break
    fi
done

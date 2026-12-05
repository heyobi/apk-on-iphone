#!/bin/sh
# Ubuntu: apt-get update hangs in CI (a normal user, untraced) since the shared-futex /
# record-lock / MAP_SHARED changes; traced it passes. Run it untraced as the normal user,
# several times; on a stall, SIGUSR2 makes lxrun print every process's threads, the
# shared-futex waiters and the record locks (aoi_lx_dump).
# usage: sudo sh tools/explore/apt_hang.sh ROOT   (an Ubuntu root)
R=$1
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
L="$DIR/build/lxrun"
U=${SUDO_UID:-1001}
cp /etc/resolv.conf "$R/etc/resolv.conf"
for i in 1 2 3 4 5 6; do
    echo "== apt-get update ($i), as uid $U"
    [ $i -eq 1 ] || [ $i -eq 4 ] && rm -rf "$R/var/lib/apt/lists/"* 2>/dev/null
    sudo -u "#$U" env LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'apt-get update 2>&1 | tail -n 3' > /tmp/apt-out.txt 2> /tmp/apt-err.txt &
    pid=$!
    n=0
    while kill -0 $pid 2>/dev/null && [ $n -lt 240 ]; do sleep 1; n=$((n + 1)); done
    if kill -0 $pid 2>/dev/null; then
        lx=$(pgrep -u "$U" -f "build/lxrun" | head -n 1)
        echo "== stalled after $n s: dump of lxrun $lx"
        kill -USR2 "$lx"; sleep 3
        cat /tmp/apt-err.txt | cut -c1-260 | tail -n 120
        cat /tmp/apt-out.txt
        pkill -9 -u "$U" -f "build/lxrun"
        break
    fi
    echo "done in $n s"; cat /tmp/apt-out.txt
done

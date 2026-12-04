#!/bin/sh
# python3 multiprocessing hangs now and then (300 s timeouts on Fedora and Rocky, passes on
# a rerun): run the same Pool(2) script many times, each with every process traced, and on
# a hang print the end of each process's trace: who waits on what.
# usage: sudo sh tools/explore/mp_hang.sh ROOT   (a Fedora/Rocky root)   N runs: MP_RUNS (60)
R=$1
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
L="$DIR/build/lxrun"
N=${MP_RUNS:-60}
cp /etc/resolv.conf "$R/etc/resolv.conf"
LXRUN_QUIET=1 timeout 2400 "$L" "$R" /bin/bash -c 'command -v python3 || dnf -y install --setopt=install_weak_deps=False python3 2>&1 | tail -n 3'
printf 'from multiprocessing import Pool\ndef f(x): return x * x\nif __name__ == "__main__":\n    with Pool(2) as p: print("pool", p.map(f, range(4)))\n' > "$R/tmp/mp.py"
hangs=0
for i in $(seq "$N"); do
    rm -f /tmp/mp-child.trace /tmp/mp-parent.trace
    t0=$(date +%s%N)
    AOI_CHILD_TRACE=/tmp/mp-child.trace LXRUN_QUIET=1 timeout -k 5 60 "$L" -t "$R" /usr/bin/python3 /tmp/mp.py > /tmp/mp-out.txt 2> /tmp/mp-parent.trace
    rc=$?
    ms=$(( ($(date +%s%N) - t0) / 1000000 ))
    echo "run $i: rc=$rc ${ms} ms $(head -c 80 /tmp/mp-out.txt | tr '\n' ' ')"
    if [ $rc -ne 0 ]; then
        hangs=$((hangs + 1))
        echo "== hang $hangs (run $i): parent, last 60 lines"
        tail -n 60 /tmp/mp-parent.trace | cut -c1-220
        echo "== children: pids seen, and each one's last 25 lines"
        for p in $(grep -ao '^\[sys [0-9]*\]' /tmp/mp-child.trace | sort -u | tr -dc '0-9
' | head -n 10); do
            echo "-- child thread $p"; grep -a "^\[sys $p\]" /tmp/mp-child.trace | tail -n 20 | cut -c1-220
        done
        echo "-- children's last 30 lines, all"; tail -n 30 /tmp/mp-child.trace | cut -c1-220
        [ $hangs -ge 3 ] && break
    fi
done
echo "== $hangs hangs in $i runs"

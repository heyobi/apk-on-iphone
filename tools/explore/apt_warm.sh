#!/bin/sh
# Why a warm apt-get update (all "Hit") rebuilds pkgcache.bin under lxrun: the lists' and the
# cache's times and sizes before and after, natively and under lxrun, and the syscalls
# that touch lists/.
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=$1; L="$DIR/build/lxrun"; NR="$R.native"
mv "$R/etc/apt/apt.conf.d/docker-clean" "$R/etc/apt/apt.conf.d/docker-clean.disabled"
rm -rf "$NR"; cp -a "$R" "$NR"
for r in "$R" "$NR"; do cp /etc/resolv.conf "$r/etc/resolv.conf"; done
mount -t proc proc "$NR/proc"; mount --rbind /dev "$NR/dev"; mount --rbind /sys "$NR/sys"
trap 'umount -R "$NR/dev" "$NR/sys" "$NR/proc" 2>/dev/null' EXIT
st() { (cd "$1/var/lib/apt/lists" && stat -c '%n %s %y' * 2>/dev/null | grep -v lock); stat -c 'cache %s %y' "$1/var/cache/apt/pkgcache.bin" 2>/dev/null; }
echo "== native"
chroot "$NR" apt-get update -qq; st "$NR" > /tmp/n1
t0=$(date +%s.%N); chroot "$NR" apt-get update -qq; echo "native warm update $(echo "$(date +%s.%N) - $t0" | bc) s"; st "$NR" > /tmp/n2
diff /tmp/n1 /tmp/n2 && echo "native: nothing changed"
echo "== lxrun"
LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'apt-get update -qq' ; st "$R" > /tmp/l1
cat /tmp/l1
t0=$(date +%s.%N); LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'apt-get update -qq'; echo "lxrun warm update $(echo "$(date +%s.%N) - $t0" | bc) s"; st "$R" > /tmp/l2
diff /tmp/l1 /tmp/l2 && echo "lxrun: nothing changed"
echo "== guest's view (stat inside lxrun)"
LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'cd /var/lib/apt/lists; stat -c "%n %s %y" * | grep -v lock; stat -c "cache %s %y" /var/cache/apt/pkgcache.bin'
echo "== syscalls on lists/ during a warm update (lxrun)"
LXRUN_QUIET=1 timeout 900 "$L" -t "$R" /bin/bash -c 'apt-get update -qq' 2>&1 >/dev/null | grep -E '^\[sys\] *(88|56|35|38|276|53|52|54)\(' | head -n 60

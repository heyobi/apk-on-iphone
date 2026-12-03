#!/bin/sh
# Exploration (.github/workflows/explore.yml, image debian, tag trixie-slim): where apt's
# time goes under lxrun. On the phone `apt install tree` took 52 s while dnf took 4.7 s.
# Step timings, whether pkgcache.bin is rebuilt on every run, syscall counts against the
# native run, and guest profiles of the slow steps.
# usage: sudo sh tools/explore/apt_speed.sh ROOT
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=$1
L="$DIR/build/lxrun"
NR="$R.native"
rm -rf "$NR"; cp -a "$R" "$NR"
for r in "$R" "$NR"; do cp /etc/resolv.conf "$r/etc/resolv.conf"; done
mount -t proc proc "$NR/proc"; mount --rbind /dev "$NR/dev"; mount --rbind /sys "$NR/sys"
trap 'umount -R "$NR/dev" "$NR/sys" "$NR/proc" 2>/dev/null' EXIT
t() {   # t LABEL CMD: wall time under lxrun
    t0=$(date +%s.%N)
    LXRUN_QUIET=1 timeout 2400 "$L" "$R" /bin/bash -c "$2" > /tmp/t.out 2>&1; rc=$?
    printf 'TIME %-55s %7.2f s (rc %d)\n' "$1" "$(echo "$(date +%s.%N) - $t0" | bc)" $rc
    tail -n 4 /tmp/t.out | sed 's/^/     | /'
}
tn() {  # tn LABEL CMD: wall time native (chroot)
    t0=$(date +%s.%N)
    timeout 600 chroot "$NR" /bin/bash -c "$2" > /tmp/t.out 2>&1; rc=$?
    printf 'NATV %-55s %7.2f s (rc %d)\n' "$1" "$(echo "$(date +%s.%N) - $t0" | bc)" $rc
}
lxs() { LXRUN_STATS=1 LXRUN_QUIET=1 timeout 2400 "$L" "$R" /bin/bash -c "$1" 2>&1 >/dev/null | grep '^\[lxrun\]'; }
cache() { ls -l --time-style=+%T.%N "$R"/var/cache/apt/*.bin 2>/dev/null | awk '{print "     cache:", $5, $6, $7}'; }

echo "== the image"
cat "$R/etc/debian_version"; ls "$R/var/lib/dpkg/info" | wc -l
cat "$R"/etc/apt/apt.conf.d/* 2>/dev/null | grep -v '^//' | grep -v '^$' | head -30

echo "== native, for scale"
tn "apt-get update"                    'apt-get update'
tn "apt-get install -s tree"           'apt-get install -s tree'
tn "apt-get install -y tree"           'apt-get install -y tree'
tn "apt-get remove -y tree"            'apt-get remove -y tree'

echo "== lxrun: update"
t "apt-get update (cold)"              'apt-get update'
cache
t "apt-get update (warm)"              'apt-get update'
cache
echo "== lxrun: is the cache rebuilt by each run?"
t "apt-cache policy tree"              'apt-cache policy tree'
cache
t "apt-cache policy tree (again)"      'apt-cache policy tree'
cache
t "apt-get install -s tree"            'apt-get install -s tree'
cache
t "apt-get install -s tree (again)"    'apt-get install -s tree'
cache
echo "== lxrun: the pieces of an install"
t "apt-get install -y --download-only tree" 'apt-get install -y --download-only tree'
t "apt-get install -y tree"            'apt-get install -y tree'
cache
t "apt-get remove -y tree"             'apt-get remove -y tree'
t "apt install -y tree (front end)"    'apt install -y tree'
t "apt-get remove -y tree"             'apt-get remove -y tree'
t "dpkg -l"                            'dpkg -l >/dev/null'
t "dpkg --status bash"                 'dpkg --status bash >/dev/null'
apt_deb=$(ls "$R"/var/cache/apt/archives/tree_*.deb 2>/dev/null | head -n 1)
if [ -n "$apt_deb" ]; then
    t "dpkg -i tree.deb"               "dpkg -i /var/cache/apt/archives/$(basename "$apt_deb")"
    t "dpkg -r tree"                   'dpkg -r tree'
fi
t "gpgv (signature check alone)"       'gpgv --keyring /usr/share/keyrings/debian-archive-keyring.gpg /var/lib/apt/lists/*InRelease >/dev/null 2>&1; true'
t "python3 -c pass"                    'python3 -c pass 2>/dev/null; true'
t "ldconfig"                           'ldconfig'
t "man-db trigger stand-in (mandb -q)" 'command -v mandb >/dev/null && mandb -q; true'

echo "== syscall and instruction counts (lxrun stats)"
for w in 'apt-cache policy tree' 'apt-get install -s tree' 'dpkg -l >/dev/null' 'apt-get install -y tree' 'apt-get remove -y tree'; do
    echo "-- $w"; lxs "$w"
done
if command -v strace >/dev/null 2>&1; then
    echo "== native syscall summary: apt-get install -y tree"
    strace -f -c -o /tmp/st.txt chroot "$NR" /bin/bash -c 'apt-get install -y tree' >/dev/null 2>&1
    sed -n '1,25p' /tmp/st.txt
    chroot "$NR" apt-get remove -y tree >/dev/null 2>&1
fi
echo "== lxrun syscall trace summary: apt-get install -s tree (top 30 calls)"
LXRUN_QUIET=1 timeout 1200 "$L" -t "$R" /bin/bash -c 'apt-get install -s tree' 2>&1 >/dev/null |
    sed -n 's/^\[sys\] *\([0-9]*\)(.*/\1/p' | sort | uniq -c | sort -rn | head -n 30

for w in "apt-cache policy tree" "apt-get install -s tree" "dpkg -l"; do
    echo "== guest profile (LXRUN_PROF): $w"
    LXRUN_PROF=/tmp/lx.prof LXRUN_QUIET=1 timeout 2400 "$L" "$R" /bin/bash -c "$w" >/dev/null 2>&1
    python3 "$DIR/tests/linux/prof_resolve.py" /tmp/lx.prof "$NR" 40
done
echo "== done"

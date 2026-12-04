#!/bin/sh
# Exploration: daily pacman on Arch Linux ARM. Each pacman run reads the sync databases
# (core.db, extra.db, ...: gzip'd tars) through libarchive and zlib, interpreted. Here: the
# same commands with the databases as plain tars (libarchive reads either), to see what is
# left. usage: sudo sh tools/explore/pacman_sync.sh IGNORED
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=${1}.alarm
L="$DIR/build/lxrun"
rm -rf "$R"
python3 "$DIR/tests/linux/fetch-alarm.py" "$R" filesystem bash coreutils pacman pacman-mirrorlist \
    archlinuxarm-keyring ca-certificates sed grep gawk findutils tar gzip xz which less nano | tail -n 1 | cut -c1-80
cp /etc/resolv.conf "$R/etc/resolv.conf"
t() {
    t0=$(date +%s.%N)
    LXRUN_QUIET=1 timeout 2400 "$L" "$R" /bin/bash -c "$2" > /tmp/t.out 2>&1; rc=$?
    printf 'TIME %-45s %7.2f s (rc %d)\n' "$1" "$(echo "$(date +%s.%N) - $t0" | bc)" $rc
    tail -n 3 /tmp/t.out | sed 's/^/     | /'
}
LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'systemd-sysusers >/dev/null 2>&1; sed -i "/^\[options\]/a DisableSandbox" /etc/pacman.conf; sed -i "s/^SigLevel.*/SigLevel = Never/" /etc/pacman.conf' >/dev/null 2>&1
t "pacman -Sy"                    'pacman -Sy --noconfirm'
ls -l "$R"/var/lib/pacman/sync/
cmds() {
    t "pacman -Ss ^tree\$ ($1)"         'pacman -Ss "^tree$"'
    t "pacman -Si tree ($1)"            'pacman -Si tree | head -n 2'
    t "pacman -S --print tree ($1)"     'pacman -S --print tree'
    t "pacman -S --print base-devel ($1)" 'pacman -S --print base-devel | wc -l'
    t "pacman -Qu ($1)"                 'pacman -Qu | wc -l'
}
cmds gz
echo "== where pacman -Si tree goes (gz)"
LXRUN_PROF=/tmp/lx.prof LXRUN_QUIET=1 timeout 1200 "$L" "$R" /bin/bash -c 'pacman -Si tree' >/dev/null 2>&1
python3 "$DIR/tests/linux/prof_resolve.py" /tmp/lx.prof "$R" 15
for d in "$R"/var/lib/pacman/sync/*.db; do gzip -dc < "$d" > "$d.tar" && mv "$d.tar" "$d"; done
ls -l "$R"/var/lib/pacman/sync/
cmds plain
echo "== where pacman -Si tree goes (plain)"
LXRUN_PROF=/tmp/lx.prof LXRUN_QUIET=1 timeout 1200 "$L" "$R" /bin/bash -c 'pacman -Si tree' >/dev/null 2>&1
python3 "$DIR/tests/linux/prof_resolve.py" /tmp/lx.prof "$R" 15
t "pacman -S tree (plain dbs)"    'pacman -S --noconfirm tree && tree --version'
t "pacman -Sy again (re-fetches gz)" 'pacman -Syy --noconfirm; file /var/lib/pacman/sync/core.db 2>/dev/null || head -c 2 /var/lib/pacman/sync/core.db | od -c | head -n 1'
echo "== done"

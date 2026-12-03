#!/bin/sh
# Exploration (.github/workflows/explore.yml, any image: the root is built here): where
# the time of the app's Arch Linux ARM first-run setup goes (lxterm Pacstrap.swift's
# /tmp/lxterm-setup.sh, step by step), then everyday pacman commands, with guest profiles
# of the slowest steps.
# usage: sudo sh tools/explore/pacman_speed.sh IGNORED
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=${1}.alarm
L="$DIR/build/lxrun"
rm -rf "$R"
ALARM_KEEP=1 python3 "$DIR/tests/linux/fetch-alarm.py" "$R" filesystem bash coreutils pacman pacman-mirrorlist \
    archlinuxarm-keyring ca-certificates sed grep gawk findutils tar gzip xz which less nano | tail -n 1
cp /etc/resolv.conf "$R/etc/resolv.conf"
ls "$R/var/cache/pacman/pkg" | wc -l
t() {   # t LABEL CMD: wall time under lxrun
    t0=$(date +%s.%N)
    LXRUN_QUIET=1 timeout 2400 "$L" "$R" /bin/bash -c "$2" > /tmp/t.out 2>&1; rc=$?
    printf 'TIME %-55s %7.2f s (rc %d)\n' "$1" "$(echo "$(date +%s.%N) - $t0" | bc)" $rc
    tail -n 3 /tmp/t.out | sed 's/^/     | /'
}
p() {   # p LABEL CMD: guest profile of a single command
    echo "== guest profile (LXRUN_PROF): $1"
    LXRUN_PROF=/tmp/lx.prof LXRUN_QUIET=1 timeout 2400 "$L" "$R" /bin/bash -c "$2" >/dev/null 2>&1
    python3 "$DIR/tests/linux/prof_resolve.py" /tmp/lx.prof "$R" 30
}
cp -a "$R" "$R.fresh"

echo "== the app's setup, step by step"
t "systemd-sysusers"        'systemd-sysusers > /dev/null 2>&1'
t "update-ca-trust"         'update-ca-trust'
t "DisableSandbox"          "grep -q '^DisableSandbox' /etc/pacman.conf || sed -i '/^\\[options\\]/a DisableSandbox' /etc/pacman.conf"
t "mirrorlist"              "printf 'Server = https://de3.mirror.archlinuxarm.org/\$arch/\$repo\\nServer = https://fl.us.mirror.archlinuxarm.org/\$arch/\$repo\\n' > /etc/pacman.d/mirrorlist"
grep -A2 "Key-Type\|Key-Length" "$R/usr/bin/pacman-key" | head -n 8
t "pacman-key --init"       'pacman-key --init'
t "pacman-key --populate"   'pacman-key --populate archlinuxarm'
t "pacman -Sy"              'pacman -Sy --noconfirm'
t "pacman -U --dbonly (all)" 'pacman -U --noconfirm --dbonly /var/cache/pacman/pkg/*.pkg.tar.*[!g]'
t "pacman -U filesystem"    "pacman -U --noconfirm --overwrite '*' /var/cache/pacman/pkg/filesystem-*.pkg.tar.*[!g]"

echo "== everyday pacman"
t "pacman -Ss tree"         'pacman -Ss "^tree$"'
t "pacman -S tree"          'pacman -S --noconfirm tree'
t "pacman -R tree"          'pacman -R --noconfirm tree'
t "pacman -Q"               'pacman -Q > /dev/null'
t "pacman -S tree (again)"  'pacman -S --noconfirm tree'

echo "== pieces"
t "gpg verify one package"  'f=$(ls /var/cache/pacman/pkg/bash-*.pkg.tar.*[!g] 2>/dev/null | head -n 1); [ -n "$f" ] && pacman-key --verify "$f.sig" "$f"'
t "xz -dc one package"      'f=$(ls /var/cache/pacman/pkg/coreutils-*.pkg.tar.xz 2>/dev/null | head -n 1); [ -n "$f" ] && xz -dc "$f" > /dev/null'
t "zstd -dc one package"    'f=$(ls /var/cache/pacman/pkg/coreutils-*.pkg.tar.zst 2>/dev/null | head -n 1); [ -n "$f" ] && zstd -dc "$f" > /dev/null'
t "sha256sum one package"   'sha256sum /var/cache/pacman/pkg/coreutils-* >/dev/null'

echo "== profiles, on a fresh copy"
rm -rf "$R"; cp -a "$R.fresh" "$R"
LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'systemd-sysusers >/dev/null 2>&1; update-ca-trust; sed -i "/^\[options\]/a DisableSandbox" /etc/pacman.conf' >/dev/null 2>&1
p "update-ca-trust (again)"  'update-ca-trust'
p "pacman-key --init"        'pacman-key --init'
LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'pacman-key --init; pacman-key --populate archlinuxarm; pacman -Sy --noconfirm' >/dev/null 2>&1
p "pacman -U --dbonly"       'pacman -U --noconfirm --dbonly /var/cache/pacman/pkg/*.pkg.tar.*[!g]'
echo "== done"

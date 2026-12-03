#!/bin/sh
# Exploration: a faster Arch Linux ARM first run for the app. pacman -U --dbonly spent its
# minutes decompressing every .pkg.tar.xz (liblzma, interpreted). Here: each package's
# signature checked by gpg with pacman's keyring, six at a time (separate processes run in
# parallel), requiring a fully trusted key; then pacman records the packages from plain
# .pkg.tar files (the app has them anyway, its own unpacker decompresses natively) with
# LocalFileSigLevel = Never, as their signatures were just checked.
# usage: sudo sh tools/explore/pacman_speed2.sh IGNORED
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=${1}.alarm
L="$DIR/build/lxrun"
rm -rf "$R"
ALARM_KEEP=1 python3 "$DIR/tests/linux/fetch-alarm.py" "$R" filesystem bash coreutils pacman pacman-mirrorlist \
    archlinuxarm-keyring ca-certificates sed grep gawk findutils tar gzip xz which less nano | tail -n 1 | cut -c1-80
cp /etc/resolv.conf "$R/etc/resolv.conf"
t() {
    t0=$(date +%s.%N)
    LXRUN_QUIET=1 timeout 2400 "$L" "$R" /bin/bash -c "$2" > /tmp/t.out 2>&1; rc=$?
    printf 'TIME %-55s %7.2f s (rc %d)\n' "$1" "$(echo "$(date +%s.%N) - $t0" | bc)" $rc
    tail -n 4 /tmp/t.out | sed 's/^/     | /'
}
# what the app's unpacker does natively: a plain .pkg.tar next to each .pkg.tar.xz
for f in "$R"/var/cache/pacman/pkg/*.pkg.tar.xz; do xz -dc "$f" > "${f%.xz}"; done
du -sh "$R/var/cache/pacman/pkg"
LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'systemd-sysusers >/dev/null 2>&1; sed -i "/^\[options\]/a DisableSandbox" /etc/pacman.conf' >/dev/null 2>&1
t "update-ca-trust"         'update-ca-trust'
t "pacman-key --init"       'pacman-key --init'
t "pacman-key --populate"   'pacman-key --populate archlinuxarm'
cat > "$R/tmp/verify.sh" <<'EOF'
#!/bin/sh
# verify.sh PACKAGE: its signature good and made by a fully trusted key of pacman's keyring
gpg --homedir /etc/pacman.d/gnupg --batch --no-tty --lock-never --no-auto-check-trustdb --status-fd 1 \
    --verify "$1.sig" "$1" 2>/dev/null | grep -qE '^\[GNUPG:\] TRUST_(FULLY|ULTIMATE)' || { echo "BAD SIGNATURE: $1"; exit 1; }
EOF
t "signatures, 6 at a time" 'ls /var/cache/pacman/pkg/*.pkg.tar.xz /var/cache/pacman/pkg/*.pkg.tar.gz 2>/dev/null | xargs -P 6 -n 1 sh /tmp/verify.sh && echo all-good'
t "signatures, one at a time" 'ls /var/cache/pacman/pkg/*.pkg.tar.xz | head -n 10 | xargs -n 1 sh /tmp/verify.sh && echo ten-good'
t "a tampered package is refused" 'f=$(ls /var/cache/pacman/pkg/which-*.pkg.tar.xz); cp "$f" /tmp/x.pkg.tar.xz; cp "$f.sig" /tmp/x.pkg.tar.xz.sig; printf x >> /tmp/x.pkg.tar.xz; sh /tmp/verify.sh /tmp/x.pkg.tar.xz; echo "rc $?"'
t "pacman -Sy"              'pacman -Sy --noconfirm'
sed 's/^#\?LocalFileSigLevel.*//; /^\[options\]/a LocalFileSigLevel = Never' "$R/etc/pacman.conf" > "$R/tmp/pacman-checked.conf"
grep -n SigLevel "$R/tmp/pacman-checked.conf"
t "pacman -U --dbonly (plain tars)" 'pacman -U --noconfirm --dbonly --config /tmp/pacman-checked.conf $(ls /var/cache/pacman/pkg/*.pkg.tar /var/cache/pacman/pkg/*.pkg.tar.gz 2>/dev/null)'
t "pacman -U filesystem"    "pacman -U --noconfirm --overwrite '*' --config /tmp/pacman-checked.conf /var/cache/pacman/pkg/filesystem-*.pkg.tar"
t "pacman -Q | wc -l"       'pacman -Q | wc -l; pacman -Qk pacman coreutils 2>&1 | tail -n 2'
t "pacman -S tree"          'pacman -S --noconfirm tree'
t "pacman -Ss tree"         'pacman -Ss "^tree$"'
echo "== where pacman -S tree goes"
LXRUN_PROF=/tmp/lx.prof LXRUN_QUIET=1 timeout 1200 "$L" "$R" /bin/bash -c 'pacman -S --noconfirm tree' >/dev/null 2>&1
python3 "$DIR/tests/linux/prof_resolve.py" /tmp/lx.prof "$R" 25
echo "== done"

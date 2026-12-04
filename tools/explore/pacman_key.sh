#!/bin/sh
# pacman-key --init with an ed25519 master key instead of RSA 4096 (the local key only
# lsigns the distribution's keys): time, and that populate and a signed install still work.
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=${1}.alarm; L="$DIR/build/lxrun"
rm -rf "$R"
python3 "$DIR/tests/linux/fetch-alarm.py" "$R" filesystem bash coreutils pacman pacman-mirrorlist archlinuxarm-keyring ca-certificates sed grep gawk findutils tar gzip xz which less | tail -n 1 | cut -c1-60
cp /etc/resolv.conf "$R/etc/resolv.conf"
printf 'Server = https://de3.mirror.archlinuxarm.org/$arch/$repo\n' > "$R/etc/pacman.d/mirrorlist"
t() { t0=$(date +%s.%N); LXRUN_QUIET=1 timeout 2400 "$L" "$R" /bin/bash -c "$2" > /tmp/t.out 2>&1; rc=$?
      printf 'TIME %-45s %7.2f s (rc %d)\n' "$1" "$(echo "$(date +%s.%N) - $t0" | bc)" $rc; tail -n 4 /tmp/t.out | sed 's/^/     | /'; }
LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'systemd-sysusers >/dev/null 2>&1; update-ca-trust; sed -i "/^\[options\]/a DisableSandbox" /etc/pacman.conf' >/dev/null 2>&1
grep -n "Key-Type\|Key-Length" "$R/usr/bin/pacman-key"
t "pacman-key --init (ed25519)" "sed -e 's/^Key-Type: RSA\$/Key-Type: eddsa/' -e 's/^Key-Length: 4096\$/Key-Curve: ed25519/' /usr/bin/pacman-key > /tmp/pacman-key && bash /tmp/pacman-key --init; gpg --homedir /etc/pacman.d/gnupg -K 2>&1 | head -n 4"
t "pacman-key --populate"        'pacman-key --populate archlinuxarm'
t "pacman -Sy, -S tree (signed)" 'pacman -Sy --noconfirm >/dev/null && pacman -S --noconfirm tree 2>&1 | tail -n 2; tree --version'
t "pacman-key --lsign check"     'pacman-key --list-sigs | grep -c "Pacman Keyring Master Key"'

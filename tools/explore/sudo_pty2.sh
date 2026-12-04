#!/bin/sh
# sudo -u USER with a terminal on stdin (script(1) gives lxrun one), as on the phone.
DIR="$(cd "$(dirname "$0")/../.." && pwd)"; R=$1; L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
LXRUN_QUIET=1 timeout 1200 "$L" "$R" /bin/bash -c 'dnf -y -q install sudo util-linux python3 >/dev/null 2>&1; useradd -m dbuser' >/dev/null 2>&1
export LXRUN_QUIET=1
echo "== tty?"; script -qec "$L $R /bin/bash -c 'tty; ls -la /dev/pts/ 2>&1 | head -n 4'" /dev/null
echo "== sudo with a terminal"; script -qec "$L $R /bin/bash -c 'sudo -u dbuser id; echo rc \$?'" /dev/null
echo "== python openpty + ptsname"; script -qec "$L $R /usr/bin/python3 -c 'import os; m=os.posix_openpt(os.O_RDWR); os.grantpt(m); os.unlockpt(m); n=os.ptsname(m); print(n); print(os.open(n, os.O_RDWR))'" /dev/null
echo "== trace"; script -qec "$L -t $R /bin/bash -c 'sudo -u dbuser id'" /tmp/s.log >/dev/null 2>&1; grep -aE '= -[0-9]+|allocate' /tmp/s.log | grep -avE '= -(11|25)\b' | tail -n 30

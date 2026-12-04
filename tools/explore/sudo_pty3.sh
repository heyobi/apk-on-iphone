#!/bin/sh
# sudo -u USER on lxrun's terminal (-i with LXRUN_KEYS: as in the app's tab), with a trace.
DIR="$(cd "$(dirname "$0")/../.." && pwd)"; R=$1; L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
LXRUN_QUIET=1 timeout 1200 "$L" "$R" /bin/bash -c 'dnf -y -q install sudo util-linux python3 >/dev/null 2>&1; useradd -m dbuser' >/dev/null 2>&1
cat > "$R/tmp/pt.py" <<'PY'
import ctypes, os
libc = ctypes.CDLL("libc.so.6", use_errno=True)
m = libc.posix_openpt(os.O_RDWR | os.O_NOCTTY); print("posix_openpt", m, os.strerror(ctypes.get_errno()))
print("grantpt", libc.grantpt(m), os.strerror(ctypes.get_errno()))
print("unlockpt", libc.unlockpt(m), os.strerror(ctypes.get_errno()))
libc.ptsname.restype = ctypes.c_char_p
n = libc.ptsname(m); print("ptsname", n, os.strerror(ctypes.get_errno()))
mm, ss = ctypes.c_int(), ctypes.c_int()
print("openpty", libc.openpty(ctypes.byref(mm), ctypes.byref(ss), None, None, None), os.strerror(ctypes.get_errno()))
print("os.openpty", os.openpty())
PY
echo "== on the terminal"
LXRUN_QUIET=1 LXRUN_KEYS='python3 /tmp/pt.py\rexit\r' timeout 120 "$L" -i "$R" /bin/bash 2>&1 | tr -d '\r' | tail -n 12
echo "== trace of sudo on the terminal"
LXRUN_QUIET=1 LXRUN_KEYS='sudo -u dbuser id\rexit\r' timeout 120 "$L" -t -i "$R" /bin/bash > /tmp/s.log 2>&1
grep -an -B12 'allocate' /tmp/s.log | grep -a '\[sys\]' | tail -n 30

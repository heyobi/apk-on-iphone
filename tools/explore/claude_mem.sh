#!/bin/sh
# Claude Code under the phone's limits: on the phone the interface dies with
# "SyntaxError: Invalid character '\0'" (and "Killed"), here it runs. Peak memory, then
# the same with the host's address space limited (ulimit -v), as iOS limits an app.
# usage: sudo sh tools/explore/claude_mem.sh ROOT   (a debian root)
R=$1
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$DIR" || exit 1
apt-get install -y -qq time >/dev/null 2>&1
cp /etc/resolv.conf "$R/etc/resolv.conf"
v=$(curl -fsSL https://downloads.claude.ai/claude-code-releases/latest)
curl -fsSL -o "$R/tmp/claude" "https://downloads.claude.ai/claude-code-releases/$v/linux-arm64/claude" && chmod +x "$R/tmp/claude"
run() {   # LIMIT_KB (0: none)
    echo "== ulimit -v ${1}"
    ( [ "$1" != 0 ] && ulimit -v "$1"; LXRUN_QUIET=1 timeout 300 /usr/bin/time -f "   peak RSS %M KB, %e s, rc %x" build/lxrun "$R" /bin/bash -c 'HOME=/root /tmp/claude -p hi < /dev/null 2>&1 | head -n 8' 2>&1 | tail -n 10 )
}
run 0
for kb in 16000000 8000000 6000000 4000000 3000000 2000000 1500000; do run $kb; done
echo "== syscalls that fail at 3 GB (trace)"
( ulimit -v 3000000; LXRUN_QUIET=1 AOI_CHILD_TRACE=/tmp/ct.txt timeout 300 build/lxrun -t "$R" /bin/bash -c 'HOME=/root /tmp/claude -p hi < /dev/null' > /tmp/t.txt 2>&1 )
cat /tmp/t.txt /tmp/ct.txt 2>/dev/null | grep -E "= -12|= -14|mmap|ENOMEM|EFAULT" | grep -E "= -" | tail -n 40

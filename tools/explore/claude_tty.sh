#!/bin/sh
# Claude Code's interactive interface on a terminal (lxrun -i): on the phone `claude -p`
# runs but `claude` alone dies with "SyntaxError: Invalid character '\0'". Then a trace
# of the failing syscalls and of what is mapped and read.
# usage: sudo sh tools/explore/claude_tty.sh ROOT   (a debian root)
R=$1
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$DIR" || exit 1
cp /etc/resolv.conf "$R/etc/resolv.conf"
v=$(curl -fsSL https://downloads.claude.ai/claude-code-releases/latest)
curl -fsSL -o "$R/tmp/claude" "https://downloads.claude.ai/claude-code-releases/$v/linux-arm64/claude" && chmod +x "$R/tmp/claude"
W='\w\w\w\w\w\w\w\w\w\w'
echo "== claude on a terminal"
LXRUN_QUIET=1 LXRUN_KEYS="HOME=/root TERM=xterm-256color /tmp/claude\r$W$W$W$W$W$W\x03\w\x03\w\x03\wexit\r" timeout 300 build/lxrun -i "$R" /bin/bash 2>&1 \
    | tr -d '\r' | sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' | grep -v "^ *$" | tail -n 40
echo "== traced (first process, failing calls and mmaps)"
LXRUN_QUIET=1 AOI_CHILD_TRACE=/tmp/ct.txt LXRUN_KEYS="HOME=/root TERM=xterm-256color exec /tmp/claude\r$W$W$W$W$W$W\x03\w\x03\w" timeout 300 build/lxrun -i -t "$R" /bin/bash > /tmp/t.txt 2>&1
wc -l /tmp/t.txt /tmp/ct.txt 2>/dev/null
grep -aE "Invalid|SyntaxError" /tmp/t.txt | head -n 5
grep -aE "= -[0-9]+" /tmp/t.txt | grep -avE "= -11$|= -2$" | awk '{print $1, $2}' | sort | uniq -c | sort -rn | head -n 30
echo "== the 150 calls before the error"
n=$(grep -anm1 "Invalid character" /tmp/t.txt | cut -d: -f1)
[ -n "$n" ] && sed -n "$((n > 150 ? n - 150 : 1)),${n}p" /tmp/t.txt | cut -c1-220
echo "== madvise, mremap, munmap, mprotect counts and the largest mmaps"
grep -aoE "\[sys\] (233|216|215|226|222)\(" /tmp/t.txt | sort | uniq -c
grep -aE "\[sys\] 233\(" /tmp/t.txt | awk '{print $3}' | sort | uniq -c | sort -rn | head
grep -aE "\[sys\] 233\(" /tmp/t.txt | head -n 30 | cut -c1-200
echo "== mmap, munmap, mprotect, mremap (all), madvise other than 3, 0x16, 0xf"
grep -aE "\[sys\] (222|215|226|216)\(" /tmp/t.txt | cut -c1-160
grep -aE "\[sys\] 233\(" /tmp/t.txt | grep -avE ", 0x3, |, 0x16, |, 0xf, " | cut -c1-160 | head -n 40
echo "== program headers of claude"
readelf -lW "$R/tmp/claude" | sed -n '/Program Headers/,/Section to/p'

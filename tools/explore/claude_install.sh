#!/bin/sh
# `claude install` (and the claude.ai install script, which runs it) says it is done but
# leaves no ~/.local/bin/claude, on the phone and here. Run it traced and show what it
# printed, what it left in ~/.local, and the system calls that failed near the end.
# usage: sudo sh tools/explore/claude_install.sh ROOT   (a debian root)
R=$1
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
v=$(curl -fsSL https://downloads.claude.ai/claude-code-releases/latest)
echo "== Claude Code $v"
curl -fsSL -o "$R/tmp/claude" "https://downloads.claude.ai/claude-code-releases/$v/linux-arm64/claude" && chmod +x "$R/tmp/claude"
echo "== claude install"
AOI_CHILD_TRACE=/tmp/ci-child.trace LXRUN_QUIET=1 timeout 900 "$L" -t "$R" /bin/bash -c 'cd /root && HOME=/root /tmp/claude install --force 2>&1; echo "rc=$?"' 2> /tmp/ci-parent.trace
echo "== ~/.local after"
find "$R/root/.local" "$R/root/.claude" -maxdepth 4 2>/dev/null | sed "s|$R||" | head -n 40
ls -la "$R/root/.local/bin" 2>&1
echo "== failed calls (negative results), last 60, both traces"
cat /tmp/ci-parent.trace /tmp/ci-child.trace | grep -a '^\[sys' | grep -a '= -[0-9]' | grep -av '= -11$' | tail -n 60 | cut -c1-200
echo "== failed calls, counted by syscall number and error"
cat /tmp/ci-parent.trace /tmp/ci-child.trace | grep -a '^\[sys' | grep -a '= -[0-9]' | sed 's/^\[sys [0-9]*\] *\([0-9]*\)(.*= \(-[0-9]*\)$/\1 \2/' | sort | uniq -c | sort -rn | head -n 25
echo "== paths it opened under .local (openat 56, mkdirat 34, symlinkat 36, renameat 38/276, linkat 37)"
grep -a 'local\|versions' /tmp/ci-parent.trace /tmp/ci-child.trace | head -n 30 | cut -c1-200
echo "== the same with the claude.ai install script"
rm -rf "$R/root/.local" "$R/root/.claude"
LXRUN_QUIET=1 timeout 900 "$L" "$R" /bin/bash -c 'cd /root && curl -fsSL https://claude.ai/install.sh | HOME=/root bash 2>&1 | tail -n 15; ls -la /root/.local/bin 2>&1; find /root/.local -maxdepth 4 | head -n 20'

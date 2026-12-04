#!/bin/sh
# Claude Code's native binary (a Bun executable) beyond --version: on the phone, `claude`
# dies with "SyntaxError: Invalid character '\0'" in an embedded chunk. Run the same here,
# with this lxrun and with the one before host memory came on first use (b49f9f6).
# usage: sudo sh tools/explore/claude_run.sh ROOT   (a debian root)
R=$1
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$DIR" || exit 1
git fetch -q --depth=20 origin linux-userland
rm -rf /tmp/old && git worktree add -q /tmp/old b49f9f6 && (cd /tmp/old && make -s build/lxrun) && cp /tmp/old/build/lxrun build/lxrun-old
cp /etc/resolv.conf "$R/etc/resolv.conf"
v=$(curl -fsSL https://downloads.claude.ai/claude-code-releases/latest)
echo "== Claude Code $v"
curl -fsSL -o "$R/tmp/claude" "https://downloads.claude.ai/claude-code-releases/$v/linux-arm64/claude" && chmod +x "$R/tmp/claude"
ls -la "$R/tmp/claude"
for b in lxrun lxrun-old; do
    for cmd in '/tmp/claude --version' '/tmp/claude --help | head -n 5' 'HOME=/root /tmp/claude -p hi < /dev/null 2>&1 | head -n 12' \
               'cd /tmp && HOME=/root /tmp/claude install 2>&1 | tail -n 12; ls -la /root/.local/bin 2>&1'; do
        echo "== $b: $cmd"
        t0=$(date +%s)
        LXRUN_QUIET=1 timeout 600 build/$b "$R" /bin/bash -c "$cmd" 2>&1 | tail -n 20
        echo "   (rc=$? $(( $(date +%s) - t0 )) s)"
    done
    rm -rf "$R/root/.local" "$R/root/.claude" "$R/root/.claude.json"
done

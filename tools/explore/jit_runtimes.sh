#!/bin/sh
# Exploration (.github/workflows/explore.yml, image debian, tag trixie-slim): JIT-based
# runtimes under lxrun. On the phone Claude Code's installer (a Bun program) ends in
# "panic: abort() called" and Node.js sometimes segfaults in npm. Runs Bun, Node.js and
# Claude Code, and on a failure shows the syscalls just before it and the ones that failed.
# usage: sudo sh tools/explore/jit_runtimes.sh ROOT
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=$1
L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
t() {   # t LABEL TIMEOUT CMD: wall time, rc and output tail under lxrun
    t0=$(date +%s.%N)
    LXRUN_QUIET=1 timeout "$2" "$L" "$R" /bin/bash -c "$3" > /tmp/t.out 2>&1; rc=$?
    printf 'TIME %-50s %7.2f s (rc %d)\n' "$1" "$(echo "$(date +%s.%N) - $t0" | bc)" $rc
    tail -n 12 /tmp/t.out | sed 's/^/     | /'
    return $rc
}
trc() {  # tr LABEL CMD: the last syscalls, signals and failures of a run
    echo "== trace: $1"
    LXRUN_QUIET=1 timeout 600 "$L" -t "$R" /bin/bash -c "$2" > /tmp/tr.out 2>&1
    echo "-- failing syscalls (number, errno: count)"
    grep -E '^\[sys\]' /tmp/tr.out | grep -E '= -[0-9]+$' | sed 's/^\[sys\] *\([0-9]*\)(.*= \(-[0-9]*\)$/\1 \2/' | sort | uniq -c | sort -rn | head -n 25
    echo "-- not implemented"; grep -E 'not implemented|aoiproc' /tmp/tr.out | sort | uniq -c | head -n 20
    echo "-- signals"; grep -E '^\[sig\]' /tmp/tr.out | head -n 30
    echo "-- last 60 lines"; tail -n 60 /tmp/tr.out
}

echo "::group::setup"
t "apt-get update"            900  'apt-get update -qq'
t "tools"                     900  'apt-get install -y -qq curl unzip ca-certificates xz-utils >/dev/null; echo ok'
echo "::endgroup::"

echo "== Bun"
t "download bun"              600  'cd /tmp && curl -fsSL -o bun.zip https://github.com/oven-sh/bun/releases/latest/download/bun-linux-aarch64.zip && unzip -oq bun.zip && ls -la bun-linux-aarch64'
B=/tmp/bun-linux-aarch64/bun
t "bun --version"             120  "$B --version" || trc "bun --version" "$B --version"
t "bun -e console.log"        120  "$B -e 'console.log(1+1)'" || trc "bun -e" "$B -e 'console.log(1+1)'"
t "bun -e loop (JIT warms)"   300  "$B -e 'let s=0; for (let i=0;i<5e7;i++) s+=i; console.log(s)'" || trc "bun loop" "$B -e 'let s=0; for (let i=0;i<5e7;i++) s+=i; console.log(s)'"
t "BUN_JSC_useJIT=0 bun -e"   300  "BUN_JSC_useJIT=0 $B -e 'console.log(2+2)'"
t "bun, no concurrent JIT"    300  "BUN_JSC_useConcurrentJIT=0 $B -e 'let s=0; for (let i=0;i<5e7;i++) s+=i; console.log(s)'"

echo "== Node.js (Debian's)"
t "apt-get install nodejs npm" 1800 'apt-get install -y -qq nodejs npm >/dev/null 2>&1; node --version; npm --version'
t "node -e"                   120  "node -e 'console.log(1+1)'" || trc "node -e" "node -e 'console.log(1+1)'"
t "node loop (JIT warms)"     300  "node -e 'let s=0; for (let i=0;i<5e7;i++) s+=i; console.log(s)'" || trc "node loop" "node -e 'let s=0; for (let i=0;i<5e7;i++) s+=i; console.log(s)'"
t "node --jitless loop"       600  "node --jitless -e 'let s=0; for (let i=0;i<5e6;i++) s+=i; console.log(s)'"
t "node, single-threaded GC"  300  "node --single-threaded -e 'let a=[]; for (let i=0;i<3e6;i++) a.push({i}); console.log(a.length)'"
t "node, allocation (GC threads)" 300 "node -e 'let a=[]; for (let i=0;i<3e6;i++) a.push({i}); console.log(a.length)'" || trc "node alloc" "node -e 'let a=[]; for (let i=0;i<3e6;i++) a.push({i}); console.log(a.length)'"
for i in 1 2 3; do
    t "npm install -g claude-code ($i)" 1800 'npm install -g @anthropic-ai/claude-code 2>&1 | tail -n 5'
done

echo "== Claude Code"
t "claude --version"          300  'claude --version' || trc "claude --version" 'claude --version'
t "native installer"          900  'curl -fsSL https://claude.ai/install.sh | bash 2>&1 | tail -n 20' || true
echo "== done"

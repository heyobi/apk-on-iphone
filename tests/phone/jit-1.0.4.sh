#!/bin/bash
# Pocket Distro: why JIT runtimes (Bun, Node.js) fail on the phone though they run on a
# Linux host (CI: tools/explore/jit_runtimes.sh passes, Claude Code installs). Run in a
# Debian tab, as root, with the accelerated engine off (Settings):
#   curl -fsSL https://raw.githubusercontent.com/heyobi/apk-on-iphone/linux-userland/tests/phone/jit-1.0.4.sh | bash
# Writes /root/Files/jit-report.txt (Files app: Pocket Distro) to send back. A few minutes.
OUT=/root/Files/jit-report.txt; mkdir -p /root/Files
exec > >(tee "$OUT") 2>&1
t() {   # t LABEL TIMEOUT COMMAND
    t0=$(date +%s.%N)
    out="$(timeout "$2" bash -c "$3" 2>&1)"; rc=$?
    printf '%-42s rc %-3s %6.1f s  %s\n' "$1" "$rc" "$(echo "$(date +%s.%N) - $t0" | bc 2>/dev/null || echo 0)" "$(printf '%s' "$out" | tail -n 3 | tr '\n' '|' | cut -c1-300)"
}
echo "== $(date -u) $(uname -a)"; cat /etc/os-release | head -n 2; nproc; free -m | head -n 2
command -v bc >/dev/null || apt-get install -y -qq bc >/dev/null 2>&1
command -v unzip >/dev/null || apt-get install -y -qq unzip >/dev/null 2>&1
echo "== Bun"
[ -x /tmp/bun-linux-aarch64/bun ] || (cd /tmp && curl -fsSL -o bun.zip https://github.com/oven-sh/bun/releases/latest/download/bun-linux-aarch64.zip && unzip -oq bun.zip)
B=/tmp/bun-linux-aarch64/bun
t "bun --version"                    60  "$B --version"
t "bun -e"                           60  "$B -e 'console.log(1+1)'"
t "bun loop (JIT)"                   300 "$B -e 'let s=0; for (let i=0;i<2e7;i++) s+=i; console.log(s)'"
t "bun, JIT off"                     120 "BUN_JSC_useJIT=0 $B -e 'console.log(2+2)'"
t "bun, no concurrent JIT"           300 "BUN_JSC_useConcurrentJIT=0 $B -e 'let s=0; for (let i=0;i<2e7;i++) s+=i; console.log(s)'"
t "bun, no Gigacage"                 120 "GIGACAGE_ENABLED=0 $B -e 'console.log(3)'"
t "bun, small heap"                  120 "BUN_JSC_forceRAMSize=268435456 $B -e 'console.log(4)'"
t "bun, signal-free GC"              120 "BUN_JSC_useConcurrentGC=0 $B -e 'console.log(5)'"
echo "== Node.js"
command -v node >/dev/null || apt-get install -y -qq nodejs >/dev/null 2>&1
t "node -e"                          120 "node -e 'console.log(1+1)'"
t "node loop (JIT)"                  300 "node -e 'let s=0; for (let i=0;i<2e7;i++) s+=i; console.log(s)'"
t "node --jitless"                   300 "node --jitless -e 'console.log(1)'"
for i in 1 2 3 4 5; do
    t "node allocation $i"           300 "node -e 'let a=[]; for (let i=0;i<2e6;i++) a.push({i}); console.log(a.length)'"
done
t "node --single-threaded x3"        600 "for i in 1 2 3; do node --single-threaded -e 'let a=[]; for (let i=0;i<2e6;i++) a.push({i}); console.log(a.length)' || exit 1; done"
echo "== Claude Code"
t "claude --version (if installed)"  120 "command -v claude && claude --version"
echo "== the engine's own log of the last crash (if any)"
dmesg 2>/dev/null | tail -n 20
echo "== saved to $OUT"

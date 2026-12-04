#!/bin/bash
# Pocket Distro 1.0.4 check on the phone, in the Debian tab (as root), after updating over
# 1.0.3 (an existing Debian, not a fresh one: the update must keep everything working):
#   curl -fsSL https://raw.githubusercontent.com/heyobi/apk-on-iphone/linux-userland/tests/phone/smoke-1.0.4.sh | bash
# Times apt (its package cache is on now, lists as .gz) and checks the rename, CPU times and
# /tmp. Writes /root/Files/smoke-1.0.4.txt. A few minutes.
OUT=/root/Files/smoke-1.0.4.txt; mkdir -p /root/Files
exec > >(tee "$OUT") 2>&1
pass=0; fail=0
ok()  { echo "  OK   $1"; pass=$((pass + 1)); }
bad() { echo "  FAIL $1 -> $2"; fail=$((fail + 1)); }
t() {   # t NAME EXPECTED COMMAND
    out="$(bash -c "$3" 2>&1)"
    if printf '%s' "$out" | grep -qF -- "$2"; then ok "$1"; else bad "$1" "$(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"; fi
}
tm() {  # tm LABEL COMMAND: wall time
    t0=$(date +%s%N); bash -c "$2" > /tmp/tm.out 2>&1; rc=$?
    printf '  TIME %-36s %6.1f s (rc %d)\n' "$1" "$(( ($(date +%s%N) - t0) / 1000000 ))e-3" $rc
}
echo "== $(date -u)"
echo "== apt settings the app applies"
t "docker-clean set aside"        "docker-clean.disabled" "ls /etc/apt/apt.conf.d/"
t "apt's package cache is on"     "pkgcache.bin"          "apt-config dump | grep -i 'Dir::Cache::pkgcache'"
t "lists fetched as .gz"          "gz"                    "apt-config dump | grep -i 'CompressionTypes::Order::'"
echo "== apt timings (compare: 1.0.3 took ~52 s for apt install tree)"
tm "apt update (first)"           "apt-get update -qq"
tm "apt-cache policy tree"        "apt-cache policy tree"
tm "apt-cache policy tree (again)" "apt-cache policy tree"
tm "apt install tree"             "apt-get install -y -qq tree"
tm "apt remove tree"              "apt-get remove -y -qq tree"
tm "apt install tree (again)"     "apt-get install -y -qq tree"
t "tree runs"                     "tree v"                "tree --version"
t "no .deb kept"                  "0"                     "ls /var/cache/apt/archives/*.deb 2>/dev/null | wc -l"
echo "== rename"
t "welcome says Pocket Distro"    "Pocket Distro"         "cat /etc/motd"
t "no LxTerm in motd or hosts"    "clean"                 "grep -l LxTerm /etc/motd /etc/hosts || echo clean"
echo "== CPU time and /tmp"
t "time: user ~ real"             "sane"                  "TIMEFORMAT='%R %U'; x=\$( { time python3 -c 'for i in range(3000000): pass'; } 2>&1 ); set -- \$x; python3 -c \"import sys; r,u=float('\$1'),float('\$2'); print('sane' if u < r*1.5+0.2 else 'wrong', r, u)\""
t "/tmp is 1777"                  "1777"                  "stat -c %a /tmp"
t "your files are still there"    "root"                  "ls -ld /root | awk '{print \$3}'"
echo "== $pass passed, $fail failed; saved to $OUT"

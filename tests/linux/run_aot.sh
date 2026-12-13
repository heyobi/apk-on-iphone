#!/bin/sh
# Test the two kinds of main executable in the bundled Debian root. Only
# their tables are linked, so a hit cannot come from libc or the loader.
# Usage: sh tests/linux/run_aot.sh ROOT [OUT]   (OUT: keep the checked C tables)
set -eu
root=$(cd "$1" && pwd)
out=${2:-}
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cc=${CC:-cc}
core=$(sed -n 's/^CORE *:= //p' Makefile)
"$cc" -O2 -std=gnu11 -Icore -o "$tmp/profile" tools/lxrun.c $core -lm -lpthread
"$cc" -O2 tools/aotgen.c -o "$tmp/aotgen"
export LXRUN_QUIET=1

# Profile the programs directly. The stripped binaries' .eh_frame gives
# function boundaries without installing debug packages into the test root.
LXRUN_PROF="$tmp/bash.prof" "$tmp/profile" "$root" /bin/bash -c \
    's=0; for ((i=0;i<30000;i++)); do ((s+=i)); done; echo "$s"'
LXRUN_PROF="$tmp/python.prof" "$tmp/profile" "$root" /usr/bin/python3 -B -c '
import json, re
s=0
for i in range(300000): s+=i
for i in range(100000): s+=i*i
print(s, len(re.findall("[0-9]+", json.dumps(list(range(10000))))))'
python3 tests/linux/prof_funcs.py "$root" 0.95 "$tmp" "$tmp"/*.prof

generate() {
    test -s "$tmp/$1.ranges"
    "$tmp/aotgen" "$root/usr/bin/$1" "deb_$2" "$tmp/aot_deb_$2.c" "$tmp/$1.ranges"
    "$cc" -O1 -w -std=gnu11 -Icore -DAOI_AOT -c "$tmp/aot_deb_$2.c" -o "$tmp/$2.o"
}
generate bash bash
generate python3.13 python
cat > "$tmp/aot_table.c" <<'EOF'
#include "aot.h"
extern const struct aoi_aot_lib aot_deb_bash, aot_deb_python;
const struct aoi_aot_lib *const aoi_aot_libs[] = { &aot_deb_bash, &aot_deb_python, 0 };
EOF
"$cc" -O2 -std=gnu11 -Icore -DAOI_AOT -o "$tmp/runner" tools/lxrun.c $core \
    "$tmp/aot_table.c" "$tmp/bash.o" "$tmp/python.o" -lm -lpthread

check() {
    label=$1
    shift
    echo "== $label"
    for enabled in 0 1; do
        if ! AOI_AOT=$enabled LXRUN_STATS=1 timeout 120 "$tmp/runner" "$root" "$@" \
                > "$tmp/out.$enabled" 2> "$tmp/log.$enabled"; then
            cat "$tmp/log.$enabled" >&2
            exit 1
        fi
        cat "$tmp/log.$enabled"
    done
    test -s "$tmp/out.0"
    diff -u "$tmp/out.0" "$tmp/out.1"
    if grep -q 'translated ahead of time' "$tmp/log.0"; then exit 1; fi
    grep -Eq 'translated ahead of time: [1-9][0-9]* runs, [1-9][0-9]* instructions' "$tmp/log.1"
}
check 'Bash (PIE)' /bin/bash -c 'for ((i=1;i<=1000;i++)); do ((s+=i*i)); done; echo "$s"; [[ $s == 333833500 ]]'
check 'Python (ET_EXEC)' /usr/bin/python3 -B -c '
import json, re
s=0
for i in range(100000): s+=i
assert s == 4999950000
print(s, re.findall("[0-9]+", json.dumps({"s": s})))'
# Debian /bin/sh is dash. No matching table until the in-place exec.
check 'execve into Python' /bin/sh -c 'exec /usr/bin/python3 -B -c "print(sum(i*i for i in range(20000)))"'
if [ -n "$out" ]; then
    mkdir -p "$out"
    cp "$tmp"/aot_*.c "$out/"
fi

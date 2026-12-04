#!/bin/sh
# tools/explore/ru.sh with this lxrun and 4a2c1c0's (before execve mapped programs from
# their file): run_rpm.sh's getrusage check broke on almalinux with 711e85e.
R=$1
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$DIR" || exit 1
git fetch -q --depth=20 origin linux-userland
rm -rf /tmp/old && git worktree add -q /tmp/old 4a2c1c0 && (cd /tmp/old && make -s build/lxrun) && cp /tmp/old/build/lxrun build/lxrun-old
for b in lxrun lxrun-old lxrun lxrun-old; do
    echo "== $b"
    sed "s|^R=\$1; L=.*|R=\$1; L=$DIR/build/$b|" tools/explore/ru.sh > /tmp/ru_$b.sh
    grep -m1 "^R=" /tmp/ru_$b.sh
    sh /tmp/ru_$b.sh "$R" 2>&1 | tail -n 8
done

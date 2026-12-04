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
echo "== the check's own form (bash execs python3), with numbers"
sed -i 's/^print("rusage".*/print("rusage", me < wall, 0.2 < kids < wall + 0.5, 0.2 < tm.children_user < wall + 0.5, me, kids, wall)/' "$R/tmp/ru.py" 2>/dev/null
cat > "$R/tmp/ru3.py" <<'PY'
import resource, subprocess, sys, time, os
w0 = time.monotonic()
subprocess.run([sys.executable, "-c", "t=__import__('time').monotonic()\nwhile __import__('time').monotonic()-t<0.5: pass"])
wall = time.monotonic() - w0
me, kids = resource.getrusage(resource.RUSAGE_SELF).ru_utime, resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime
print("rusage", me < wall, me, kids, wall, time.process_time())
PY
for b in lxrun lxrun-old lxrun lxrun-old; do
    echo "-- $b"
    LXRUN_QUIET=1 build/$b "$R" /bin/bash -c 'python3 /tmp/ru3.py' 2>&1 | tail -n 3
    LXRUN_QUIET=1 build/$b "$R" /bin/bash -c 'exec python3 -c "import time; print(\"startup cpu\", time.process_time())"' 2>&1 | tail -n 2
done

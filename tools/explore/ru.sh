#!/bin/sh
# getrusage/times numbers under lxrun (debugging tests/linux/run_rpm.sh's check).
R=$1; L="$(cd "$(dirname "$0")/../.." && pwd)/build/lxrun"
cat > "$R/tmp/ru.py" <<'PY'
import resource, subprocess, sys, time, os
w0 = time.monotonic()
subprocess.run([sys.executable, "-c", "t=__import__('time').monotonic()\nwhile __import__('time').monotonic()-t<0.5: pass\nimport resource; print('child self', resource.getrusage(0).ru_utime, __import__('time').process_time())"])
wall = time.monotonic() - w0
print("wall", wall, "self", resource.getrusage(0), "children", resource.getrusage(-1), "times", os.times())
r = os.fork()
if r == 0:
    t = time.monotonic()
    while time.monotonic() - t < 0.5: pass
    os._exit(0)
print("wait4", os.wait4(r, 0), "children now", resource.getrusage(-1).ru_utime)
PY
LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'python3 /tmp/ru.py; time (python3 -c "for i in range(2000000): pass")'

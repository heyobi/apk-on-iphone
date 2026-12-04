#!/bin/sh
# /tmp's mode in a root unpacked by a non-root tar, and whether a non-root guest user can
# use it under lxrun (the app's bundled Debian is made that way).
DIR="$(cd "$(dirname "$0")/../.." && pwd)"; R=$1; L="$DIR/build/lxrun"
stat -c 'host: %a %U %n' "$R/tmp" "$R/var/tmp"
LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'stat -c "guest: %a %n" /tmp /var/tmp; su nobody -s /bin/sh -c "touch /tmp/x && echo nobody-writes-tmp || echo nobody-cannot"; python3 -c "import tempfile; print(tempfile.gettempdir())" 2>&1; useradd -m bob && su bob -c "mktemp && echo bob-ok"' 2>&1

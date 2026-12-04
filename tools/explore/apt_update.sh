#!/bin/sh
# Cold apt-get update under lxrun with the settings that decide what is decompressed:
# the Docker image's GzipIndexes (lists kept recompressed) and the compression fetched.
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=$1; L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
mv "$R/etc/apt/apt.conf.d/docker-clean" "$R/etc/apt/apt.conf.d/docker-clean.disabled"
cat "$R/etc/apt/apt.conf.d/docker-gzip-indexes"
t() { t0=$(date +%s.%N); LXRUN_QUIET=1 timeout 2400 "$L" "$R" /bin/bash -c "rm -rf /var/lib/apt/lists/* /var/cache/apt/*.bin; apt-get update $2; ls /var/lib/apt/lists | head -n 20; du -sh /var/lib/apt/lists; apt-cache policy tree >/dev/null" > /tmp/t.out 2>&1; rc=$?
      printf 'TIME %-50s %7.2f s (rc %d)\n' "$1" "$(echo "$(date +%s.%N) - $t0" | bc)" $rc; grep -E "Fetched|M\s|lists_|Packages" /tmp/t.out | head -n 8 | sed 's/^/     | /'; }
t "as shipped"                       ''
t "GzipIndexes off"                  '-o Acquire::GzipIndexes=false'
t "GzipIndexes off, gz preferred"    '-o Acquire::GzipIndexes=false -o Acquire::CompressionTypes::Order::=gz'
t "GzipIndexes off, xz"              '-o Acquire::GzipIndexes=false -o Acquire::CompressionTypes::Order::=xz'
t "no pdiffs, GzipIndexes off"       '-o Acquire::GzipIndexes=false -o Acquire::PDiffs=false'
echo "== warm"; LXRUN_QUIET=1 "$L" "$R" /bin/bash -c "apt-get update -o Acquire::GzipIndexes=false" >/dev/null 2>&1; t0=$(date +%s.%N); LXRUN_QUIET=1 "$L" "$R" /bin/bash -c "apt-get update -o Acquire::GzipIndexes=false" > /tmp/t.out 2>&1; echo "TIME warm update, GzipIndexes off $(echo "$(date +%s.%N) - $t0" | bc) s"

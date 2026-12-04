#!/bin/sh
# Upgrade check for the app's apt settings: lists an earlier update kept as .lz4 (the
# Docker image's GzipIndexes) still read after zz-pocketdistro turns GzipIndexes off.
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=$1; L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'apt-get update -qq; ls /var/lib/apt/lists | grep Packages'
mv "$R/etc/apt/apt.conf.d/docker-clean" "$R/etc/apt/apt.conf.d/docker-clean.disabled"
printf '%s\n' 'APT::Keep-Downloaded-Packages "false";' 'Binary::apt::APT::Keep-Downloaded-Packages "false";' 'Acquire::GzipIndexes "false";' 'Acquire::CompressionTypes::Order { "gz"; };' > "$R/etc/apt/apt.conf.d/zz-pocketdistro"
LXRUN_QUIET=1 "$L" "$R" /bin/bash -c 'apt-config dump | grep -iE "GzipIndexes|CompressionTypes::Order|Keep-Downloaded"; apt-cache policy tree | head -n 3; apt-get install -y tree 2>&1 | tail -n 1; tree --version; ls /var/cache/apt/archives/*.deb 2>/dev/null | wc -l; apt-get update 2>&1 | tail -n 2; ls /var/lib/apt/lists | grep Packages; apt-cache policy tree | head -n 2' 2>&1

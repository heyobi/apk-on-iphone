#!/bin/sh
# Exploration (image debian, tag trixie-slim): Pocket Distro 1.0.5's exact zz-pocketdistro,
# docker-clean set aside as the app does; does `apt update` print the hint?
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=$1
L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
C="$R/etc/apt/apt.conf.d"
[ -f "$C/docker-clean" ] && mv "$C/docker-clean" "$C/docker-clean.disabled"
cat > "$C/zz-pocketdistro" <<'CONF'
// Pocket Distro: apt's package cache stays on (docker-clean.disabled turned it off);
// downloaded packages are not kept, as before; lists are fetched as .gz and kept as they are.
APT::Keep-Downloaded-Packages "false";
Binary::apt::APT::Keep-Downloaded-Packages "false";
Acquire::GzipIndexes "false";
Acquire::CompressionTypes::Order { "gz"; };
// An interactive apt update pauses on "Reading package lists" while apt rebuilds its cache;
// it looked stuck to people trying it, so apt says so first (apt-get, which scripts use, stays quiet).
Binary::apt::APT::Update::Pre-Invoke { "echo 'Pocket Distro: apt update takes about half a minute here. After the download it rests on Reading package lists for a while; it is working.'"; };

CONF
ls -la "$C"
echo "== apt-config dump (Pre-Invoke)"
LXRUN_QUIET=1 "$L" "$R" /bin/sh -c 'apt-config dump | grep -i invoke'
echo "== apt update"
LXRUN_QUIET=1 timeout 900 "$L" "$R" /bin/bash -c 'apt update 2>&1' | head -n 8
echo "== apt update again"
LXRUN_QUIET=1 timeout 900 "$L" "$R" /bin/bash -c 'apt update 2>&1' | head -n 4
echo "== done"

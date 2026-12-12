#!/bin/sh
# Exploration (image debian, tag trixie-slim): Pocket Distro's apt.conf.d line that has an
# interactive `apt update` say it pauses on "Reading package lists". Checks apt accepts it,
# that apt in a terminal prints the note and that apt-get, and apt in a pipe, stay quiet.
# usage: sudo sh tools/explore/apt_hint.sh ROOT
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=$1
L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
cat > "$R/etc/apt/apt.conf.d/zz-hint" <<'EOF'
Binary::apt::APT::Update::Pre-Invoke { "[ -t 1 ] && echo 'Pocket Distro: apt update takes about half a minute here. After the download it rests on Reading package lists for a while; it is working.' || true"; };
EOF
x() { echo "== $1"; LXRUN_QUIET=1 timeout 900 "$L" "$R" /bin/bash -c "$2" 2>&1 | grep -E 'Pocket Distro|^E:|^W:|rror|Reading package' | head -n 8; }
x "apt-config dump (apt)"   'apt-config dump | grep -i pre-invoke; echo dump-ok'
x "apt update in a pipe"    'apt update 2>&1 | head -n 3'
x "apt-get update"          'apt-get update 2>&1 | tail -n 2'
echo "== apt update in a terminal (script)"
apt-get install -y -qq bsdutils > /dev/null 2>&1
LXRUN_QUIET=1 timeout 900 script -qec "$L $R /usr/bin/apt update" /dev/null 2>&1 | tr -d '\r' | grep -E 'Pocket Distro|^E:|Reading package' | head -n 5
echo "== done"

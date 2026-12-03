#!/bin/sh
# Exploration (.github/workflows/explore.yml, any image: the roots are fetched here): the
# package manager of every distribution the app offers, timed under lxrun on the same
# runner: first metadata refresh, a second one, a small install, and a removal. Which one
# should be the default is decided from this table.
# usage: sudo sh tools/explore/distro_bench.sh BASE
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
B=$1
L="$DIR/build/lxrun"
row() { printf '%-14s %-28s %8s s  rc %s\n' "$1" "$2" "$3" "$4"; }
t() {   # t DISTRO LABEL CMD
    t0=$(date +%s.%N)
    LXRUN_QUIET=1 timeout 2400 "$L" "$R" /bin/sh -c "$3" > /tmp/t.out 2>&1; rc=$?
    row "$1" "$2" "$(printf '%.1f' "$(echo "$(date +%s.%N) - $t0" | bc)")" $rc
    [ $rc -ne 0 ] && tail -n 4 /tmp/t.out | sed 's/^/     | /'
}
bench() {   # bench NAME IMAGE TAG UPDATE INSTALL REMOVE
    R=$B.$1; rm -rf "$R"
    sh "$DIR/tests/linux/fetch-image.sh" "$R" "$3" "$2" > /dev/null 2>&1 || { row "$1" "fetch failed" - -; return; }
    cp /etc/resolv.conf "$R/etc/resolv.conf"
    t "$1" "refresh (cold)" "$4"
    t "$1" "refresh (warm)" "$4"
    t "$1" "install tree" "$5"
    t "$1" "remove tree" "$6"
    t "$1" "install tree (again)" "$5"
    rm -rf "$R"
}
bench debian    debian              trixie-slim 'apt-get update'  'apt-get install -y tree' 'apt-get remove -y tree'
bench ubuntu    ubuntu              26.04       'apt-get update'  'apt-get install -y tree' 'apt-get remove -y tree'
bench alpine    alpine              latest      'apk update'      'apk add tree'            'apk del tree'
bench fedora    fedora              latest      'dnf -y makecache' 'dnf -y install tree'    'dnf -y remove tree'
bench almalinux almalinux           10          'dnf -y makecache' 'dnf -y install tree'    'dnf -y remove tree'
bench rocky     rockylinux/rockylinux 10        'dnf -y makecache' 'dnf -y install tree'    'dnf -y remove tree'
bench opensuse  opensuse/tumbleweed latest      'zypper -n refresh' 'zypper -n install tree' 'zypper -n remove tree'
echo "== done"

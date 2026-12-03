#!/bin/sh
# apt_speed.sh with the fix the app applies: the Docker image's docker-clean (which turns
# apt's package cache off and deletes it after every dpkg run) set aside, and downloaded
# .debs not kept (lxterm Distros.swift, aptCache).
# usage: sudo sh tools/explore/apt_speed2.sh ROOT
R=$1
for f in "$R"/etc/apt/apt.conf.d/docker-*; do echo "--- $f"; cat "$f"; done
mv "$R/etc/apt/apt.conf.d/docker-clean" "$R/etc/apt/apt.conf.d/docker-clean.disabled"
printf 'APT::Keep-Downloaded-Packages "false";\nBinary::apt::APT::Keep-Downloaded-Packages "false";\n' > "$R/etc/apt/apt.conf.d/zz-pocketdistro"
exec sh "$(dirname "$0")/apt_speed.sh" "$R"

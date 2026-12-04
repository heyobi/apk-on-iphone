#!/bin/sh
# OpenJDK installs now (/proc is a mount point), but javac aborts (rc 134, a HotSpot
# fatal error). Install it, run java -version and javac, and print the hs_err report's
# head: the signal, the problematic frame and the thread's stack.
# usage: sudo sh tools/explore/java_crash.sh ROOT   (a debian root)
R=$1
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
LXRUN_QUIET=1 timeout 3000 "$L" "$R" /bin/bash -c 'export DEBIAN_FRONTEND=noninteractive; apt-get update -qq &&
    apt-get install -y -qq --no-install-recommends default-jdk-headless' > /tmp/jdk-apt.txt 2>&1; echo "apt rc=$?"; tail -n 5 /tmp/jdk-apt.txt
printf 'public class Hello { public static void main(String[] a) { System.out.println("java ok"); } }\n' > "$R/tmp/Hello.java"
for cmd in 'java -version' 'java -Xint -version' 'java -XX:TieredStopAtLevel=1 -version' 'java -Xshare:off -version' \
           'java -XX:+UseSerialGC -Xshare:off -version' 'cd /tmp && javac Hello.java && java Hello' \
           'cd /tmp && javac -J-Xint -J-XX:+UseSerialGC -J-Xshare:off Hello.java && java -Xint Hello'; do
    echo "== $cmd"
    rm -f "$R"/tmp/hs_err_pid*.log "$R"/root/hs_err_pid*.log
    LXRUN_QUIET=1 timeout 600 "$L" "$R" /bin/bash -c "$cmd" 2>&1 | tail -n 6; echo "rc=$?"
    for f in "$R"/tmp/hs_err_pid*.log "$R"/root/hs_err_pid*.log; do
        [ -f "$f" ] || continue
        echo "-- $f"
        sed -n '1,40p' "$f"
        echo "-- stack, registers"
        grep -a -A25 "^Native frames" "$f" | head -n 30
        grep -a -A6 "^siginfo" "$f" | head -n 8
        break
    done
done

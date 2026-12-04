#!/bin/sh
# Exploration: Arch Linux ARM's pacman libraries translated ahead of time (core/aot.c), as
# tools/aot-build-debian.sh does in the app's repo for apt. ALARM has no debug packages:
# function bounds come from each library's .eh_frame (tests/linux/prof_resolve.py).
# Checks that every command gives the same output, and times it.
# usage: sudo sh tools/explore/aot_arch.sh IGNORED
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=${1}.alarm
cd "$DIR" || exit 1
CORE=$(sed -n 's/^CORE *:= //p' Makefile)
rm -rf "$R"
python3 tests/linux/fetch-alarm.py "$R" filesystem bash coreutils pacman pacman-mirrorlist \
    archlinuxarm-keyring ca-certificates sed grep gawk findutils tar gzip xz which less nano | tail -n 1 | cut -c1-80
cp /etc/resolv.conf "$R/etc/resolv.conf"
cc -O2 -Wall -o build/aotgen tools/aotgen.c || exit 1
L=build/lxrun
LXRUN_QUIET=1 $L "$R" /bin/bash -c 'systemd-sysusers >/dev/null 2>&1; sed -i "/^\[options\]/a DisableSandbox" /etc/pacman.conf; sed -i "s/^SigLevel.*/SigLevel = Never/" /etc/pacman.conf; pacman -Sy --noconfirm' >/dev/null 2>&1
echo "== training"
rm -rf build/prof build/ranges; mkdir -p build/prof; k=0
for cmd in 'pacman -Si tree' 'pacman -Ss json' 'pacman -S --print base-devel' 'pacman -Qi bash' 'pacman -Ql coreutils | wc -l' \
           'pacman -S --print python nodejs git' 'pacman -Sl core | wc -l' 'pacman -Qk coreutils'; do
    k=$((k + 1))
    LXRUN_PROF=build/prof/$k.prof LXRUN_QUIET=1 timeout 1200 $L "$R" /bin/bash -c "$cmd" > /dev/null 2>&1
done
python3 tests/linux/prof_resolve.py build/prof/1.prof "$R" 20
PROF_EXCLUDE='^~?_*(mem(cpy|move|set|chr|cmp)|rawmemchr|str(len|nlen|chr|chrnul|rchr|cmp|ncmp|cpy)|stpcpy)(_|$)' \
    python3 tests/linux/prof_funcs.py "$R" 0.99 build/ranges build/prof/*.prof
echo "== translated"
LIBS="arch_z:usr/lib/libz.so.1 arch_archive:usr/lib/libarchive.so.13 arch_alpm:usr/lib/libalpm.so.16 arch_libc:usr/lib/libc.so.6 arch_ldso:usr/lib/ld-linux-aarch64.so.1 arch_pacman:usr/bin/pacman arch_crypto:usr/lib/libcrypto.so.3 arch_bash:usr/bin/bash"
rm -rf build/aot build/aot_*.o; mkdir -p build/aot
TABLE="#include \"aot.h\"
"; REFS=""; total=0
for l in $LIBS; do
    name=${l%%:*}; real=$(readlink -f "$R/${l#*:}")
    [ -f "$real" ] || { echo "   (no ${l#*:})"; continue; }
    rf="build/ranges/$(basename "$real").ranges"
    [ -s "$rf" ] || { echo "   (no samples in $(basename "$real"))"; continue; }
    build/aotgen "$real" "$name" "build/aot/aot_$name.c" "$rf" || { rm -f "build/aot/aot_$name.c"; continue; }
    cc -O1 -g0 -w -std=gnu11 -Icore -DAOI_AOT -c "build/aot/aot_$name.c" -o "build/aot_$name.o" || { rm -f "build/aot/aot_$name.c"; continue; }
    sz=$(stat -c %s "build/aot_$name.o"); total=$((total + sz)); echo "   $name $((sz / 1024)) KiB"
    TABLE="${TABLE}extern const struct aoi_aot_lib aot_$name;
"; REFS="$REFS &aot_$name,"
done
printf "#ifdef AOI_AOT\n${TABLE}const struct aoi_aot_lib *const aoi_aot_libs[] = {$REFS 0 };\n#endif\n" > build/aot/aot_table.c
cc -O2 -g -std=c11 -Icore -DAOI_AOT -o build/lxrun-aot tools/lxrun.c $CORE build/aot_*.o build/aot/aot_table.c -lm -lpthread || { echo "link failed"; exit 1; }
check() {
    for b in lxrun lxrun-aot; do
        t0=$(date +%s.%N)
        LXRUN_QUIET=1 timeout 1200 build/$b "$R" /bin/bash -c "$2" > /tmp/out.$b 2>&1
        echo "$(date +%s.%N) - $t0" | bc > /tmp/t.$b
    done
    if cmp -s /tmp/out.lxrun /tmp/out.lxrun-aot; then same=same; else same=DIFFERENT; fi
    a=$(cat /tmp/t.lxrun); b=$(cat /tmp/t.lxrun-aot)
    printf '%-32s interpreted %6.2f s   translated %6.2f s   %4.0f%%   output %s\n' "$1" "$a" "$b" "$(echo "100 * (1 - $b / $a)" | bc -l)" "$same"
    [ $same = same ] || diff /tmp/out.lxrun /tmp/out.lxrun-aot | head -n 6
}
echo "== checks"
check "pacman -Si tree"          'pacman -Si tree'
check "pacman -Ss ^tree\$"       'pacman -Ss "^tree$"'
check "pacman -S --print vim git" 'pacman -S --print vim git'
check "pacman -S --print base-devel" 'pacman -S --print base-devel | sort'
check "pacman -Qi bash"          'pacman -Qi bash'
check "pacman -Ss lib | wc -l"   'pacman -Ss lib | wc -l'
check "pacman -S tree, -R tree"  'pacman -S --noconfirm --overwrite "*" tree >/dev/null 2>&1; pacman -Q tree; pacman -R --noconfirm tree >/dev/null 2>&1; pacman -Q tree 2>&1'
echo "== done"

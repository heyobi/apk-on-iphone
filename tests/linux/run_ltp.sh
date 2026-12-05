#!/bin/sh
# Conformance with Linux, measured: the Linux Test Project's system call tests (runtest/
# syscalls, ~1,400 tests) built in a Debian root, run there natively (chroot on the arm64
# runner) and then under lxrun. A test counts for the core if it passes natively; the
# conformance is the share of those that also pass under lxrun. A test skipped (TCONF) or
# failing natively says something about the runner, not about the core, and is left out.
# usage: sudo sh tests/linux/run_ltp.sh ROOT OUT   (a Debian root, network needed)
# OUT gets native.txt and lxrun.txt ("TAG RC SECONDS"), summary.txt, and the logs of the
# tests that pass natively but not under lxrun.
set -u
R=$1
OUT=$2
L="$(cd "$(dirname "$0")/../.." && pwd)/build/lxrun"
V=20260930
J=${LTP_JOBS:-4}
mkdir -p "$OUT"
cp /etc/resolv.conf "$R/etc/resolv.conf"
chown -R 0:0 "$R"; chmod 1777 "$R/tmp"                            # (unpacked by the runner's user)

mnt()  { mount -t proc proc "$R/proc"; mount --rbind /dev "$R/dev"; mount -t sysfs sys "$R/sys"; }
umnt() { umount -l "$R/proc" "$R/dev" "$R/sys" 2>/dev/null; }

echo "== building LTP $V (natively, in the root)"
mnt
chroot "$R" /bin/sh -c 'export DEBIAN_FRONTEND=noninteractive; apt-get update -qq && apt-get install -y -qq --no-install-recommends gcc make autoconf automake m4 pkg-config bzip2 libc6-dev linux-libc-dev > /dev/null' || exit 1
B=https://github.com/linux-test-project/ltp/releases/download/$V/ltp-full-$V.tar.bz2
curl -fsSL -o "$R/tmp/ltp.tar.bz2" "$B" && curl -fsSL -o /tmp/ltp.sha256 "$B.sha256" || exit 1
(cd "$R/tmp" && sed 's|  .*|  ltp.tar.bz2|' /tmp/ltp.sha256 | sha256sum -c -) || exit 1
chroot "$R" /bin/sh -c 'cd /tmp && tar xjf ltp.tar.bz2 && cd ltp-full-* && ./configure --prefix=/opt/ltp > /dev/null &&
    make -j8 -C lib > /dev/null && make -j8 -C testcases/lib > /dev/null 2>&1 &&
    make -k -j8 -C testcases/kernel/syscalls > /dev/null 2>&1;
    make -k -C testcases/lib install > /dev/null 2>&1; make -k -C testcases/kernel/syscalls install > /dev/null 2>&1
    mkdir -p /opt/ltp/runtest && cp runtest/syscalls /opt/ltp/runtest/; ls /opt/ltp/testcases/bin | wc -l' || exit 1

# One test, inside the root: one.sh MODE TAG CMD (CMD as runtest/syscalls writes it).
cat > "$R/opt/ltp/one.sh" <<'EOF'
mode=$1; tag=$2; shift 2
export LTPROOT=/opt/ltp PATH=/opt/ltp/testcases/bin:$PATH TMPDIR=/tmp
[ "$mode" = lxrun ] && export LTP_TIMEOUT_MUL=6                    # (an interpreter: slower)
mkdir -p /opt/ltp/out/$mode
cd /tmp
exec /bin/sh -c "$*" > /opt/ltp/out/$mode/$tag.log 2>&1
EOF
# Natively: in a container (its own pids, no network, no clock or mount rights), never on the
# runner itself: as root there, tests that set the time or signal every process cut the
# runner off. native.sh "TAG CMD..." -> appends "TAG RC SECONDS" to /out/native.txt.
cat > "$R/opt/ltp/native.sh" <<'EOF'
set -- $1; tag=$1; shift
t0=$(date +%s)
timeout -k 5 120 /bin/sh /opt/ltp/one.sh native "$tag" "$@"
echo "$tag $? $(( $(date +%s) - t0 ))" >> /out/native.txt
EOF
umnt
grep -v '^\s*#' "$R/opt/ltp/runtest/syscalls" | grep -v '^\s*$' > "$OUT/list.txt"
echo "$(wc -l < "$OUT/list.txt") tests"

echo "== natively (docker)"
: > "$OUT/native.txt"
tar -C "$R" -c . | docker import - ltp-root > /dev/null || exit 1
timeout 5400 docker run --rm --network none -v "$OUT":/out ltp-root /bin/sh -c 'xargs -P 8 -I{} sh /opt/ltp/native.sh {} < /out/list.txt'
awk '$2 == 0 { print $1 }' "$OUT/native.txt" | sort > "$OUT/native-pass.txt"
echo "$(wc -l < "$OUT/native-pass.txt") pass natively"

# Under lxrun: as the runner's own user (the guest still sees root). host.sh "TAG CMD..."
cat > /tmp/ltp-host.sh <<EOF
set -- \$1; tag=\$1; shift
t0=\$(date +%s)
LXRUN_QUIET=1 timeout -k 5 400 "$L" "$R" /bin/sh /opt/ltp/one.sh lxrun "\$tag" "\$@"
echo "\$tag \$? \$(( \$(date +%s) - t0 ))" >> "$OUT/lxrun.txt"
EOF
U=${SUDO_UID:-1001}; G=${SUDO_GID:-1001}
chown -R "$U:$G" "$R" "$OUT" /tmp/ltp-host.sh
echo "== under lxrun (the tests that pass natively)"
: > "$OUT/lxrun.txt"; chown "$U:$G" "$OUT/lxrun.txt"
awk 'NR == FNR { ok[$1] = 1; next } ok[$1]' "$OUT/native-pass.txt" "$OUT/list.txt" > "$OUT/list-lx.txt"
t0=$(date +%s)
sudo -u "#$U" sh -c "xargs -P $J -I{} sh /tmp/ltp-host.sh {} < '$OUT/list-lx.txt'"
echo "lxrun: $(( $(date +%s) - t0 )) s"

python3 - "$OUT" <<'EOF'
import collections, os, re, sys
out = sys.argv[1]
def load(n):
    r = {}
    for line in open(os.path.join(out, n)):
        p = line.split()
        if len(p) >= 2: r[p[0]] = int(p[1])
    return r
nat, lx = load("native.txt"), load("lxrun.txt")
base = sorted(t for t, rc in nat.items() if rc == 0)
ok = [t for t in base if lx.get(t) == 0]
kinds = collections.Counter()
for t in base:
    rc = lx.get(t)
    kinds["pass" if rc == 0 else "skipped (TCONF)" if rc == 32 else "timeout" if rc in (124, 137) else "no result" if rc is None else "fail"] += 1
bad = collections.Counter(re.sub(r"\d+(_\d+)?$", "", t) for t in base if lx.get(t) != 0)
with open(os.path.join(out, "summary.txt"), "w") as f:
    f.write(f"LTP syscalls: {len(nat)} tests, {len(base)} pass natively, {len(ok)} of them under lxrun: "
            f"{100 * len(ok) / max(1, len(base)):.1f} %\n")
    f.write("under lxrun: " + ", ".join(f"{k} {v}" for k, v in kinds.most_common()) + "\n")
    f.write("failing, by system call: " + ", ".join(f"{k} {v}" for k, v in bad.most_common(60)) + "\n")
    f.write("failing tests: " + " ".join(t for t in base if lx.get(t) != 0) + "\n")
print(open(os.path.join(out, "summary.txt")).read())
EOF
mkdir -p "$OUT/logs"
for t in $(awk '{ print $1 }' "$OUT/native-pass.txt"); do
    grep -q "^$t 0 " "$OUT/lxrun.txt" || cp "$R/opt/ltp/out/lxrun/$t.log" "$OUT/logs/" 2>/dev/null
done

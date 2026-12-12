#!/bin/sh
# Exploration (.github/workflows/explore.yml, image debian, tag trixie-slim): on the phone
# Node.js sometimes ended `npm install -g @anthropic-ai/claude-code` in "Segmentation
# fault" (the first run finished, the second crashed). Repeats npm installs from a cold
# cache and runs V8 workloads that lean on its helper threads (concurrent JIT, parallel
# GC, worker_threads), counting crashes; the first crash of each kind is traced.
# usage: sudo sh tools/explore/node_stress.sh ROOT
DIR="$(cd "$(dirname "$0")/../.." && pwd)"
R=$1
L="$DIR/build/lxrun"
cp /etc/resolv.conf "$R/etc/resolv.conf"
FAILS=0
t() {   # t LABEL TIMEOUT CMD: wall time, rc and output tail under lxrun
    t0=$(date +%s.%N)
    LXRUN_QUIET=1 timeout "$2" "$L" "$R" /bin/bash -c "$3" > /tmp/t.out 2>&1; rc=$?
    printf 'TIME %-52s %7.2f s (rc %d)\n' "$1" "$(echo "$(date +%s.%N) - $t0" | bc)" $rc
    if [ $rc -ne 0 ]; then FAILS=$((FAILS+1)); tail -n 15 /tmp/t.out | sed 's/^/     | /'; fi
    return $rc
}
TRACED=""
trc() {  # trc KEY LABEL CMD: once per KEY, the signals and last syscalls of a failing run
    case " $TRACED " in *" $1 "*) return;; esac
    TRACED="$TRACED $1"
    echo "== trace: $2"
    LXRUN_QUIET=1 timeout 1800 "$L" -t "$R" /bin/bash -c "$3" > /tmp/tr.out 2>&1
    echo "-- rc $?; signals"; grep -E '^\[sig\]' /tmp/tr.out | tail -n 20
    echo "-- not implemented"; grep -E 'not implemented|aoiproc' /tmp/tr.out | sort | uniq -c | head -n 20
    echo "-- failing syscalls (number, errno: count)"
    grep -E '^\[sys\]' /tmp/tr.out | grep -E '= -[0-9]+$' | sed 's/^\[sys\] *\([0-9]*\)(.*= \(-[0-9]*\)$/\1 \2/' | sort | uniq -c | sort -rn | head -n 20
    echo "-- last 80 lines"; tail -n 80 /tmp/tr.out
}

echo "::group::setup"
t "apt-get update"              900  'apt-get update -qq'
t "nodejs npm"                  1800 'apt-get install -y -qq --no-install-recommends nodejs npm ca-certificates >/dev/null 2>&1; node --version; npm --version'
echo "::endgroup::"

NPM='npm cache clean --force >/dev/null 2>&1; npm uninstall -g @anthropic-ai/claude-code >/dev/null 2>&1; npm install -g --no-fund --no-audit @anthropic-ai/claude-code 2>&1 | tail -n 3; claude --version'
echo "== npm install -g claude-code, cold cache, 10 times"
i=1; while [ $i -le 10 ]; do
    t "npm install ($i)" 1800 "$NPM" || trc npm "npm install" "$NPM"
    i=$((i+1))
done
echo "== npm install, warm cache, 5 times"
i=1; while [ $i -le 5 ]; do
    t "npm install warm ($i)" 1800 'npm install -g --no-fund --no-audit @anthropic-ai/claude-code 2>&1 | tail -n 2'
    i=$((i+1))
done

JIT='let f=(n)=>{let s=0;for(let i=0;i<n;i++)s+=Math.sqrt(i)*((i&7)+1);return s}; let r=0; for(let k=0;k<40;k++) r+=f(2e5+k); console.log("jit", r>0)'
GC='let keep=[]; for(let r=0;r<30;r++){let a=[]; for(let i=0;i<2e5;i++) a.push({i, s:"x"+i, o:{v:[i,i+1]}}); keep.push(a.slice(0,1000));} console.log("gc", keep.length)'
WK='const {Worker}=require("worker_threads"); let done=0; for(let w=0;w<4;w++){ const t=new Worker("let s=0; for(let i=0;i<3e6;i++) s+=i%7; require(\"worker_threads\").parentPort.postMessage(s)",{eval:true}); t.on("message",()=>{ if(++done==4) console.log("workers ok") }); t.on("error",e=>{console.log("worker error",e); process.exit(3)}) }'
ZL='const z=require("zlib"); let p=[]; for(let i=0;i<16;i++) p.push(new Promise(r=>z.gzip(Buffer.alloc(4e6,i),(e,b)=>z.gunzip(b,(e2,c)=>r(c.length))))); Promise.all(p).then(v=>console.log("zlib", v.length))'
echo "== V8 helper threads, 8 rounds each"
for name in JIT GC WK ZL; do
    eval "code=\$$name"
    i=1; while [ $i -le 8 ]; do
        t "node $name ($i)" 600 "node -e '$code'" || trc "$name" "node $name" "node -e '$code'"
        i=$((i+1))
    done
done
echo "== the same with V8's helper threads off (does a crash need them?)"
t "node GC --single-threaded"    600 "node --single-threaded -e '$GC'"
t "node JIT --no-concurrent-recompilation" 600 "node --no-concurrent-recompilation -e '$JIT'"
echo "== done: $FAILS failed runs"

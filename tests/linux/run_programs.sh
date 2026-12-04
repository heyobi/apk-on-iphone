#!/bin/sh
# Popular programs in a Debian root, as people run them on the phone: language runtimes
# (Node, Bun, Python, Java, Go), tools (git, vim, tmux) and Claude Code, each without a
# terminal and, where people use it that way, on one (lxrun -i, keys typed in). A change
# that breaks one of them shows here before it reaches a TestFlight build: Claude Code's
# interface died on the phone while every check without a terminal passed.
# usage: sh tests/linux/run_programs.sh ROOT   (a Debian root, network needed)
set -u
R=$1
L="$(cd "$(dirname "$0")/../.." && pwd)/build/lxrun"
fail=0; n=0
cp /etc/resolv.conf "$R/etc/resolv.conf"

ok()  { echo "OK   $1 ($2 s)"; n=$((n + 1)); }
bad() { echo "FAIL $1 ($2 s)"; n=$((n + 1)); fail=$((fail + 1)); printf '%s\n' "$3" | tail -n 8 | sed 's/^/     | /'; }

check() {   # check NAME EXPECTED TIMEOUT COMMAND: without a terminal
    t0=$(date +%s)
    out="$(LXRUN_QUIET=1 timeout "$3" "$L" "$R" /bin/bash -c "$4" 2>&1)"; rc=$?
    t=$(( $(date +%s) - t0 ))
    if [ $rc -eq 0 ] && printf '%s\n' "$out" | grep -qF -- "$2"; then ok "$1" $t; else bad "$1 (rc=$rc)" $t "$out"; fi
}

tty() {     # tty NAME EXPECTED TIMEOUT KEYS: on a terminal; output without escapes and spaces
    t0=$(date +%s)
    out="$(LXRUN_QUIET=1 LXRUN_KEYS="$4" timeout "$3" "$L" -i "$R" /bin/bash 2>&1 | tr -d '\r' \
           | sed 's/\x1b\[[0-9;?<>=]*[a-zA-Z~]//g; s/\x1b[]P][^\x07]*\x07//g; s/\x1b[()][0-9A-Z]//g; s/\x1b[78=>]//g')"
    t=$(( $(date +%s) - t0 ))
    if printf '%s\n' "$out" | tr -d ' ' | grep -qF -- "$2"; then ok "$1 (terminal)" $t; else bad "$1 (terminal)" $t "$out"; fi
}

W='\w\w\w\w\w'                                                   # five seconds
echo "== installing (apt, bun.sh, claude.ai)"
LXRUN_QUIET=1 timeout 3000 "$L" "$R" /bin/bash -c 'export DEBIAN_FRONTEND=noninteractive; apt-get update -qq &&
    apt-get install -y -qq --no-install-recommends nodejs npm python3 default-jdk-headless golang-go git vim tmux curl unzip ca-certificates' > /tmp/progs-apt.txt 2>&1 \
    || { echo "FAIL apt-get install"; fail=$((fail + 1)); n=$((n + 1)); grep -aiE "error|warning|fail|exception" /tmp/progs-apt.txt | head -n 30 | sed 's/^/     | /'
         echo "== openjdk's postinst again, traced"
         LXRUN_QUIET=1 timeout 600 "$L" "$R" /bin/bash -c 'sh -x /var/lib/dpkg/info/openjdk-21-jre-headless:arm64.postinst configure 2>&1 | tail -n 25; dpkg --configure -a 2>&1 | tail -n 5'; }
LXRUN_QUIET=1 timeout 900 "$L" "$R" /bin/bash -c 'curl -fsSL https://bun.sh/install | bash' > /tmp/progs-bun.txt 2>&1 || tail -n 5 /tmp/progs-bun.txt
v=$(curl -fsSL https://downloads.claude.ai/claude-code-releases/latest)
curl -fsSL -o "$R/usr/local/bin/claude" "https://downloads.claude.ai/claude-code-releases/$v/linux-arm64/claude" && chmod +x "$R/usr/local/bin/claude"
cat > "$R/tmp/Hello.java" <<'EOF'
public class Hello { public static void main(String[] a) throws Exception {
    var t = new Thread(() -> System.out.println("java thread ok")); t.start(); t.join();
    System.out.println("java " + java.util.stream.IntStream.range(0, 1000).sum()); } }
EOF
cat > "$R/tmp/hello.go" <<'EOF'
package main
import ("fmt"; "sync")
func main() { var wg sync.WaitGroup; s := make([]int, 8)
    for i := range s { wg.Add(1); go func(i int) { defer wg.Done(); s[i] = i * i }(i) }
    wg.Wait(); t := 0; for _, v := range s { t += v }; fmt.Println("go", t) }
EOF

echo "== without a terminal"
check "node"              "node 499500"        300  'node -e "let s=0; for (let i=0;i<1000;i++) s+=i; console.log(\"node\", s)"'
check "node: fs, child"   "child ok"           300  'node -e "require(\"fs\").writeFileSync(\"/tmp/n.txt\",\"x\"); console.log(require(\"child_process\").execSync(\"echo child ok\").toString())"'
check "npm"               "npm-ok"             300  'npm --version >/dev/null && echo npm-ok'
check "bun"               "bun 499500"         300  '~/.bun/bin/bun -e "let s=0; for (let i=0;i<1000;i++) s+=i; console.log(\"bun\", s)"'
check "python3"           "py 499500"          300  'python3 -c "import json, threading; t=threading.Thread(target=lambda: None); t.start(); t.join(); print(\"py\", sum(range(1000)))"'
check "java (javac, run)" "java 499500"        900  'cd /tmp && javac Hello.java && java -Xshare:off Hello'
check "go run"            "go 140"             1200 'cd /tmp && HOME=/root GOCACHE=/tmp/gocache go run hello.go'
check "git"               "first commit"       300  'cd /tmp && rm -rf g && git init -q g && cd g && echo a > a && git add a && git -c user.name=t -c user.email=t@t commit -qm "first commit" && git log --oneline'
check "tmux"              "tmux-ok"            120  'tmux new -d "echo tmux-ok > /tmp/tm.txt"; sleep 3; cat /tmp/tm.txt; tmux kill-server 2>/dev/null; true'
check "claude --version"  "(Claude Code)"      120  'claude --version'
check "claude -p"         "Not logged in"      600  'HOME=/root claude -p hi < /dev/null; true'   # (exits 1 without a login)

echo "== on a terminal"
tty "python3 REPL"        "py-repl-42"         180  "python3\r$W""print('py-repl-'+str(6*7))\r\w\w\x04\wexit\r"
tty "node REPL"           "42"                 240  "node\r$W$W""40+2\r\w\w.exit\r\wexit\r"
tty "vim"                 "vim-saved"          180  "vim /tmp/v.txt\r$W""ivim-saved\e:wq\r\w\wcat /tmp/v.txt\r\wexit\r"
tty "claude"              "WelcometoClaudeCode" 600 "HOME=/root TERM=xterm-256color claude\r$W$W$W$W$W$W$W$W$W$W$W$W\x03\w\x03\w\wexit\r"

echo "== $((n - fail)) of $n passed"
exit $fail

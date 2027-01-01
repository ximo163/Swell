#!/bin/bash
# 量空闲时的开销：界面测试连上两台服务器后什么都不做，这里从外面量 CPU 时间。
# 先量在前台，再量在后台（窗口还看得见，但别的程序在前面）。结果写到 build/idle.txt。
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/shots
bash scripts/ui-test.sh test7Idle > build/idle-test.log 2>&1 &
test=$!

masters() { pgrep -f 'ssh .*-M -S' | wc -l; }
# ps 给的是累计 CPU 时间，写法是 [时:]分:秒.百分秒。
seconds() { ps -o cputime= -p "$1" | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; print s }'; }

for _ in $(seq 120); do [ "$(masters)" -ge 2 ] && break; sleep 1; done
app=$(pgrep -x Swell | head -n 1)
[ -n "$app" ] || { cat build/idle-test.log; exit 1; }
screen=$(pgrep -x WindowServer | head -n 1)
began=$(date +%s)

measure() {
  local a=$(seconds "$app") w=$(seconds "$screen") span=20
  sleep $span
  awk -v n="$1" -v a="$a" -v b="$(seconds "$app")" -v w="$w" -v x="$(seconds "$screen")" -v t=$span \
    'BEGIN { printf "空闲 %s：Swell %.1f%%，WindowServer %.1f%%\n", n, (b - a) / t * 100, (x - w) / t * 100 }' | tee -a build/idle.txt
  sample "$app" 5 -file "build/shots/idle-$1.txt" > /dev/null 2>&1
}

: > build/idle.txt
sleep 15
measure 前台
sleep $((began + 65 - $(date +%s)))
measure 后台
wait $test
status=$?
[ $status = 0 ] || tail -n 30 build/idle-test.log
# 正常是 5% 上下。超过 20% 说明又有东西在一直重画。
grep -oE 'Swell [0-9]+' build/idle.txt | awk '$2 > 20 { bad = 1 } END { exit bad }' || { echo "空闲时占用太高"; status=1; }
exit $status

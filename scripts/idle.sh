#!/bin/bash
# 量空闲时的开销：界面测试连上两台服务器后什么都不做，这里从外面量 CPU 时间。每个主题各量一遍。
# 先量在前台，再量在后台（窗口还看得见，但别的程序在前面）。结果写到 build/idle.txt。
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/shots
: > build/idle.txt
swiftc -O scripts/usage.swift -o build/usage || exit 1

masters() { pgrep -f 'ssh .*-M -S' | wc -l; }
# ps 给的是累计 CPU 时间，写法是 [时:]分:秒.百分秒。
seconds() { ps -o cputime= -p "$1" | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; print s }'; }

measure() { # 主题 前台还是后台
  local a=$(seconds "$app") w=$(seconds "$screen") d=$(build/usage "$app" | cut -d' ' -f1) span=20
  sleep $span
  awk -v n="$1 $2" -v a="$a" -v b="$(seconds "$app")" -v w="$w" -v x="$(seconds "$screen")" -v d="$d" -v e="$(build/usage "$app" | cut -d' ' -f1)" -v t=$span \
    'BEGIN { printf "空闲 %s：Swell %.1f%%，WindowServer %.1f%%，写盘 %.0f KB\n", n, (b - a) / t * 100, (x - w) / t * 100, (e - d) / 1024 }' | tee -a build/idle.txt
  sample "$app" 5 -file "build/shots/idle-$1-$2.txt" > /dev/null 2>&1
}

status=0
# 前面的用例是被直接结束的，留下的连接会让下面数错。
pkill -f 'ssh .*-M -S'
for theme in mac fluid stream; do
  TEST_RUNNER_SWELL_IDLE_THEME=$theme bash scripts/ui-test.sh test7Idle > build/idle-test.log 2>&1 &
  test=$!
  for _ in $(seq 120); do [ "$(masters)" -ge 2 ] && break; sleep 1; done
  for _ in $(seq 10); do app=$(pgrep -x Swell | head -n 1); [ -n "$app" ] && break; sleep 1; done
  [ -n "$app" ] || { cat build/idle-test.log; exit 1; }
  screen=$(pgrep -x WindowServer | head -n 1)
  began=$(date +%s)
  sleep 15
  measure $theme 前台
  sleep $((began + 65 - $(date +%s)))
  measure $theme 后台
  wait $test || { tail -n 30 build/idle-test.log; status=1; }
  # 上一轮的连接要先退干净，下一轮才数得准。
  pkill -f 'ssh .*-M -S'
  for _ in $(seq 20); do [ "$(masters)" -eq 0 ] && break; sleep 1; done
done
# 正常是 5% 上下。超过 20% 说明又有东西在一直重画。
grep -oE 'Swell [0-9]+' build/idle.txt | awk '$2 > 20 { bad = 1 } END { exit bad }' || { echo "空闲时占用太高"; status=1; }
# 刚连上的那一会儿系统自己会写几十 KB（窗口状态之类），不操作时不该有更多。
grep -oE '写盘 [0-9]+' build/idle.txt | awk '$2 > 200 { bad = 1 } END { exit bad }' || { echo "空闲时在写盘"; status=1; }
exit $status

#!/bin/bash
# 量反复点一个地方时的开销：界面测试连上服务器后把按钮的位置放进剪贴板，这里用系统的鼠标事件每 0.5 秒点一下。
# 用法：toggle.sh <panel|fold>-<主题[:变体]>…   结果写到 build/toggle.txt，调用栈写到 build/shots/toggle-*.txt。
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/shots
: > build/toggle.txt
swiftc -O scripts/click.swift -o build/click || exit 1

seconds() { ps -o cputime= -p "$1" | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; print s }'; }

status=0
for item in "$@"; do
  pkill -f 'ssh .*-M -S'
  echo none | pbcopy
  what=${item%%-*} theme=${item#*-} variant=
  [[ $theme == *:* ]] && variant=${theme#*:} theme=${theme%%:*}
  RUN_NAME=$what$variant TEST_RUNNER_SWELL_IDLE_THEME=$theme TEST_RUNNER_SWELL_VARIANT=$variant \
    bash scripts/ui-test.sh test9Toggle > "build/toggle-$item.log" 2>&1 &
  test=$!
  for _ in $(seq 120); do place=$(pbpaste); [[ $place == at* ]] && break; sleep 1; done
  [[ $place == at* ]] || { echo "$item 没有准备好"; tail -n 30 "build/toggle-$item.log"; wait $test; status=1; continue; }
  read -r _ x y fx fy <<< "$place"
  [ "$what" = fold ] && x=$fx y=$fy
  app=$(pgrep -x Swell | head -n 1)
  screen=$(pgrep -x WindowServer | head -n 1)
  sleep 3
  # 偶数次，量完面板是关着的。
  build/click "$x" "$y" 60 500 &
  clicker=$!
  sleep 2
  a=$(seconds "$app") w=$(seconds "$screen")
  sleep 15
  b=$(seconds "$app") v=$(seconds "$screen")
  awk -v n="$item" -v a="$a" -v b="$b" -v w="$w" -v v="$v" \
    'BEGIN { printf "开关 %s：Swell %.1f%%，WindowServer %.1f%%\n", n, (b - a) / 15 * 100, (v - w) / 15 * 100 }' | tee -a build/toggle.txt
  sample "$app" 8 1 -file "build/shots/toggle-${item/:/-}.txt" > /dev/null 2>&1
  screencapture -x "build/shots/80-toggle-${item/:/-}.png"
  wait $clicker
  wait $test || { tail -n 30 "build/toggle-$item.log"; status=1; }
done
exit $status

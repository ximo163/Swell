#!/bin/bash
# 量反复点击时的开销，每个主题一遍：先反复开关健康面板，再反复折叠文件夹，每 0.5 秒点一下。
# 界面测试连上服务器后把两处的位置放进剪贴板，这里用系统的鼠标事件从外面点。
# 结果写到 build/toggle.txt，调用栈写到 build/shots/toggle-*.txt。超过下面的门槛就算失败。
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/shots
: > build/toggle.txt
for tool in click usage; do swiftc -O scripts/$tool.swift -o build/$tool || exit 1; done

seconds() { ps -o cputime= -p "$1" | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; print s }'; }

# 门槛按这台没有独立显卡的机器实测定，比真机高：2027-01-02 量到 原生 6/4，流动 17/17，溪流 45/33（面板/折叠）。
# 只许往下调。溪流还没达到标准（反复操作 15%），先拦住变得更差。
limit() {
  case "$1" in mac) echo 12;; fluid) echo 25;; stream) echo 55;; esac
}

measure() { # 主题 做什么 x y
  # 偶数次，量完和开始时一样。
  build/click "$3" "$4" 40 500 &
  local clicker=$!
  sleep 2
  local a=$(seconds "$app") w=$(seconds "$screen") d=$(build/usage "$app" | cut -d' ' -f1)
  sleep 10
  awk -v n="$1 $2" -v a="$a" -v b="$(seconds "$app")" -v w="$w" -v x="$(seconds "$screen")" -v d="$d" -v e="$(build/usage "$app" | cut -d' ' -f1)" \
    -v most="$(limit "$1")" \
    'BEGIN { cpu = (b - a) * 10; kb = (e - d) / 20 / 1024
      printf "反复点 %s：Swell %.1f%%，WindowServer %.1f%%，每次写盘 %.0f KB\n", n, cpu, (x - w) * 10, kb
      if (cpu > most || kb > 40) { printf "反复点 %s 超标：上限 %d%%、40 KB\n", n, most; exit 1 } }' | tee -a build/toggle.txt || status=1
  sample "$app" 5 1 -file "build/shots/toggle-$1-$2.txt" > /dev/null 2>&1
  wait $clicker
}

status=0
for theme in mac fluid stream; do
  pkill -f 'ssh .*-M -S'
  echo none | pbcopy
  TEST_RUNNER_SWELL_IDLE_THEME=$theme bash scripts/ui-test.sh test9Toggle > "build/toggle-$theme.log" 2>&1 &
  test=$!
  for _ in $(seq 120); do place=$(pbpaste); [[ $place == at* ]] && break; sleep 1; done
  if [[ $place != at* ]]; then
    echo "$theme 没有准备好"
    tail -n 30 "build/toggle-$theme.log"
    wait $test
    status=1
    continue
  fi
  read -r _ x y fx fy <<< "$place"
  app=$(pgrep -x Swell | head -n 1)
  screen=$(pgrep -x WindowServer | head -n 1)
  sleep 2
  measure $theme 面板 "$x" "$y"
  sleep 2
  measure $theme 折叠 "$fx" "$fy"
  wait $test || { tail -n 30 "build/toggle-$theme.log"; status=1; }
done
exit $status

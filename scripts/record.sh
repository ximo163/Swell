#!/bin/bash
# 边录屏边跑一条命令，返回那条命令的结果。用法：record.sh <输出.mov> <命令…>
# screencapture 偶尔到时间不退出，所以限时等它，不行就结束它。
movie=$1
shift
mkdir -p "$(dirname "$movie")"
screencapture -v -V "${SECONDS_TO_RECORD:-80}" "$movie" &
recorder=$!
sleep 2
"$@"
status=$?
for _ in $(seq 90); do kill -0 $recorder 2>/dev/null || break; sleep 1; done
kill -INT $recorder 2>/dev/null && sleep 3 && kill -9 $recorder 2>/dev/null
exit $status

#!/bin/bash
# 临时：脱离我们的代码，用同样的参数手工起主连接
set -x
d=$(mktemp -d /tmp/mux.XXXX)
c=(-F /dev/null -i "$SWELL_TEST_KEY" -p "$SWELL_TEST_PORT" -l "$SWELL_TEST_USER" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
sleep 8 | ssh -v "${c[@]}" -M -S "$d/m" -N -T -o ControlPersist=no -- 127.0.0.1 > "$d/out" 2> "$d/err" &
sleep 2
ls -la "$d"
timeout 5 ssh "${c[@]}" -S "$d/m" -O check -- 127.0.0.1; echo "check=$?"
pid=$(pgrep -f "$d/m" | head -1); ls -la "/proc/$pid/fd" || lsof -p "$pid"
sleep 1; tail -25 "$d/err"
ls -la /tmp | head -40

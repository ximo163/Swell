#!/bin/bash
# 在 CI 机器上起一个真的 sshd（端口 2222）、一个测试用户和一个要登录的代理。
# 只用于一次性的 GitHub Actions 机器：它会新建系统用户。把要用的变量写到标准输出。
set -euo pipefail

[ -n "${CI:-}" ] || { echo "只能在 CI 上运行" >&2; exit 1; }
cd "$(dirname "$0")"
# 不用默认的临时目录：macOS 上它只有本用户能进，sshd 以测试用户的身份读不到授权文件。
dir=$(mktemp -d /tmp/swell-fixture.XXXXXX)
port=2222
proxy_port=2223
locked_port=2224
slow_port=2225
user=swelltest
password="Tide-$RANDOM-$RANDOM"

if [ "$(uname)" = Darwin ]; then
  sudo sysadminctl -addUser "$user" -password "$password" -shell /bin/zsh >&2
  sudo createhomedir -c -u "$user" >&2
  # “远程登录”只放行名单里的人，名单是一个组；不加进去会被 PAM 拒绝。
  sudo dseditgroup -o edit -a "$user" -t user com.apple.access_ssh >&2 || true
  # 免得第一次登录的 zsh 停在新用户向导里。
  sudo -u "$user" touch "/Users/$user/.zshrc"
else
  sudo useradd -m -s /bin/bash "$user"
  echo "$user:$password" | sudo chpasswd
  sudo mkdir -p /run/sshd
fi

ssh-keygen -q -t ed25519 -N "" -f "$dir/host"
ssh-keygen -q -t ed25519 -N "" -f "$dir/key"
cp "$dir/key.pub" "$dir/authorized_keys"
chmod 755 "$dir"
cat > "$dir/sshd_config" <<EOF
Port $port
ListenAddress 127.0.0.1
ListenAddress ::1
HostKey $dir/host
PidFile $dir/pid
AuthorizedKeysFile $dir/authorized_keys
StrictModes no
UsePAM yes
PasswordAuthentication yes
KbdInteractiveAuthentication yes
AllowTcpForwarding yes
MaxStartups 100
Subsystem sftp internal-sftp
EOF
sudo /usr/sbin/sshd -f "$dir/sshd_config" -E "$dir/sshd.log" >&2
# 另一个不许转发的，用来验“服务器不允许”。
sed -e "s/^Port .*/Port $locked_port/" -e 's/^AllowTcpForwarding .*/AllowTcpForwarding no/' -e "s#^PidFile .*#PidFile $dir/locked.pid#" \
  "$dir/sshd_config" > "$dir/locked_config"
sudo /usr/sbin/sshd -f "$dir/locked_config" -E "$dir/sshd.log" >&2

nohup python3 proxy.py "$proxy_port" > "$dir/proxy.log" 2>&1 &
# 一来一回 0.3 秒的线路，用来量慢网络下翻目录要多久。
nohup python3 slowlink.py "$slow_port" "$port" 0.15 > "$dir/slow.log" 2>&1 &

for p in $port $locked_port $proxy_port $slow_port; do
  for _ in $(seq 50); do nc -z 127.0.0.1 "$p" 2>/dev/null && break; sleep 0.2; done
  nc -z 127.0.0.1 "$p" || { echo "端口 $p 没有起来" >&2; sudo cat "$dir/sshd.log" "$dir/proxy.log" >&2; exit 1; }
done
# 先用系统 ssh 确认环境本身是好的，免得把环境问题当成代码问题查。
ssh -F /dev/null -i "$dir/key" -p "$port" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes \
  "$user@127.0.0.1" 'echo fixture-ready' >&2 || { sudo cat "$dir/sshd.log" >&2; exit 1; }

cat <<EOF
SWELL_TEST_PORT=$port
SWELL_TEST_LOCKED_PORT=$locked_port
SWELL_TEST_PROXY_PORT=$proxy_port
SWELL_TEST_SLOW_PORT=$slow_port
SWELL_TEST_USER=$user
SWELL_TEST_PASSWORD=$password
SWELL_TEST_KEY=$dir/key
SWELL_TEST_DIR=$dir
EOF

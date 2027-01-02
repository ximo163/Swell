# 编译和测试

需要 macOS 和 Xcode 26 以上（SwiftTerm 要求 Swift 6.2）。做出来的 App 支持 macOS 14 以上，苹果芯片和 Intel 都行。

```bash
brew install xcodegen
xcodegen generate      # 按 project.yml 生成 Swell.xcodeproj，不提交
open Swell.xcodeproj
```

核心层是普通的 Swift 包，在 Linux 上也能编译和测试：

```bash
swift build
swift test             # 没有 ssh 环境时，连接相关的用例会跳过
```

想看界面又不想动自己的配置，启动时设 `SWELL_CONFIG_DIR` 指到别的文件夹。

## Actions 跑什么

`.github/workflows/ci.yml`，每次推到 main 和每个 PR 都跑。

| 任务 | 做什么 |
|---|---|
| `core`（Ubuntu、macOS 各一次） | 单元测试，再对着真的 sshd 和代理测连接、密码、断线重连、代理、跳板机、转发、文件 |
| `app`（macOS） | 编译通用二进制，启动真的 App，像用户一样操作一遍并截图 |

- `scripts/ssh-fixture.sh` 起两个 sshd（一个不许转发）、建测试用户、起代理和一条慢线路（`slowlink.py`，只加延迟）。它会新建系统用户，所以只许在 CI 上运行。
- 产物 `Swell` 是可以直接用的 App，`shots` 是每一步的截图。改界面后先看截图。

界面测试分几段，由 `scripts/ui-test.sh` 逐段跑：浅色中文主流程、深色英文重新打开、动画录屏、和访达互相拖文件、两台服务器抢同一个端口、文件夹和选项、三个主题各走一遍（录屏 `themes.mov`）。除了最后一段，用的都是默认的“原生”主题。

- GitHub 的 macOS 机器默认打开了“减弱动态效果”，看动画前要先关掉（第三段会关）。前两段正好验证关掉动画也能用。
- 测试框架模拟汉字按键的方式和真的输入法不同，会把终端里的命令打乱，所以测试里用粘贴。**真实输入法在终端里的表现还没有验证过。**
- 端口转发面板在滚动状态时，测试框架会报里面的按钮“点不到”（Not hittable），但在同一位置点鼠标是有反应的。测试里按坐标点。框架为什么误报还没查清。
- `scripts/idle.sh` 量空闲时的开销，每个主题一遍：连两台服务器，什么都不做，从外面看 CPU 时间，并用 `sample` 抓下主线程在忙什么（产物 `shots` 里的 `idle-*.txt`）。Swell 超过 20% 就算失败。那台机器没有独立显卡，数字只适合前后对比：

  | 连两台，什么都不做 | Swell 前台 / 后台 | WindowServer 前台 / 后台 |
  |---|---|---|
  | 0.3.0 | 41% / 36% | 39% / 30% |
  | 水波和读数不再定时动 | 4% / 1% | 31% / 2% |
  | 光标也不闪 | 5% / 3% | 9% / 8% |

- 拖出文件的测试要拖到访达窗口，那台机器的桌面不接收。
- 任务显示“取消”、一步都没跑，多半是 GitHub 当时分不到 macOS 机器，重跑即可。

只在 macOS 26（苹果芯片）上实际运行过。macOS 14、15 和 Intel 是按编译目标支持的，还没有实机验证。

没有 Mac 时也能开发：改完推上去，看 Actions 的结果和截图。

## 发布

目前没有正式发布，也没有开发者签名，从 Actions 产物里下载。

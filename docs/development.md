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

- `scripts/ssh-fixture.sh` 起 sshd、建测试用户、起代理。它会新建系统用户，所以只许在 CI 上运行。
- 产物 `Swell` 是可以直接用的 App，`shots` 是每一步的截图。改界面后先看截图。

没有 Mac 时也能开发：改完推上去，看 Actions 的结果和截图。

## 发布

目前没有正式发布，也没有开发者签名，从 Actions 产物里下载。

# Swell

macOS 上的原生 SSH 客户端，SwiftUI 编写。三个主题，布局、按钮和动画各不相同，换主题就像换了一款软件；文件、端口转发、健康状态收在面板里，用时才出来。

<img src="design/icon.svg" width="120" alt="Swell 图标：一条弯成 S 形的溪流">

| 浅色 | 深色 |
|---|---|
| ![浅色界面，文件面板里是文件列表和传输记录](docs/images/light.png) | ![深色界面，文件面板里是文件列表](docs/images/dark.png) |

- 用系统自带的 `ssh` 连接，`~/.ssh/config`、ssh-agent、已有密钥照常生效
- 拖进来就上传，双击就下载；支持文件夹
- 服务器忙不忙，看罐子里的水位；每台有自己的颜色，不容易敲错机器
- 服务器放进文件夹，可以搜索；界面和终端都有浅色深色，终端有多套配色
- SOCKS5、HTTP 代理和跳板机
- 本地、远程、动态端口转发：哪条通了、哪条没成一眼看得到，没成的写明原因，包括端口被哪个程序占着
- 配置加密存在 `~/.config/swell/`，密钥在这台 Mac 的登录钥匙串里
- 简体中文、繁體中文、English

需要 macOS 14 或更新。

## 安装

在 [Actions](../../actions/workflows/ci.yml) 里打开最近一次成功的运行，下载 `Swell`，解压后拖进“应用程序”。

目前没有苹果开发者签名，第一次打开会被拦住。先运行下面这句，再打开：

```bash
xattr -dr com.apple.quarantine /Applications/Swell.app
```

更新到新版本后第一次打开，系统会要登录密码来读取钥匙串，点“始终允许”。

## 文档

- [功能说明](specs/product.md)
- [架构和取舍](docs/architecture.md)、[编译和测试](docs/development.md)、[设计语言](docs/design.md)

终端控件用的是 [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm)（MIT）。

# LinkRouter

一个极轻量的 macOS 原生菜单栏浏览器链接分流工具（类似 Velja / Finicky 的纯 Swift 精简实现）。

- **零第三方依赖**：纯 Swift + AppKit / SwiftUI 编写，编译后二进制仅 ~635 KB，纯本地运行不联网。
- **穿透子进程溯源**：基于 AppleEvent `keySenderPIDAttr` + `proc_pidpath` + `sysctl` 父进程链回溯，准确识别包含 Electron Helper 子进程或命令行调用在内的外层来源 `.app`。
- **双维度分流**：支持按 **来源应用程序（Source App）** 和 **域名后缀 / IP（Domain / Host）** 将网页链接自动路由到不同浏览器（如 AI 工具点开的链接走 Chrome，日常与办公软件默认走 Edge）。
- **隐私友好**：无 Dock 图标、无中转弹窗；内存级最近分流日志自动剥离 URL Query 参数（`?token=...`），退出即销毁不落盘。

## 编译与安装

要求：macOS 13.0+（Apple Silicon），已安装 Xcode Command Line Tools（含 `swiftc`）。

```zsh
# 仅编译打包（输出至 build/LinkRouter.app）
zsh build.sh

# 编译并安装到 /Applications、注册系统 URL 处理器后启动
zsh install.sh
```

启动后在设置窗口顶部点击 **设为系统默认浏览器**，并在系统弹窗中确认即可生效。

> **注意**：若使用带内置浏览器面板的应用（如 Antigravity 桌面版），需在该应用的 `Settings → Browser` 中将 `Open Links In` 设为 `External Browser`（或按住 `⌘` 点击链接），链接才会交由系统默认浏览器与 LinkRouter 分流。

## 配置文件路径

规则持久化保存在：
`~/Library/Application Support/LinkRouter/config.json`

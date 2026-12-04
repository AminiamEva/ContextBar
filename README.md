# ContextBar

ContextBar 面向搭载 Apple Silicon 的 MacBook，在 macOS 菜单栏的空白区域提供与前台应用相关的控制项。项目目前处于 P0，安装后会在系统菜单栏显示带退出菜单的原生状态项。Option 激活和触控板输入从后续阶段开始验证。

## 安装 P0 构建

在仓库的 Actions 页面打开成功的 **macOS arm64** 运行，下载 **ContextBar-arm64** 产物。解压 Actions 的下载文件，再解压里面的 `ContextBar-arm64.zip`，将 `ContextBar.app` 移至「应用程序」。标签构建将同一个 ZIP 附在 GitHub Release 中。

应用包设置的最低系统版本为 macOS 14，当前 CI 使用 Apple Silicon 的 macOS 26。目标设备为 Apple Silicon MacBook Air，macOS 27.2.1 上的菜单栏和触控板行为需要真机验收。P0 无需系统权限。应用采用临时代码签名，未进行 Apple 公证，首次打开时可能需要在「系统设置 → 隐私与安全性」中手动允许打开。

## 开发

项目使用 Swift Package Manager 和 AppKit。源码、工作流和打包脚本都在此仓库中。推送分支或提交 PR 后，在 GitHub Actions 的远程 Apple Silicon runner 上检查编译警告、代码签名和 AppKit 启动。物理触控板和菜单栏目测验收在实际 MacBook 上进行。参见[技术调研与验收顺序](Docs/Architecture.md)。

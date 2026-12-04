# ContextBar

ContextBar 面向搭载 Apple Silicon 的 MacBook，在 macOS 菜单栏的空白区域提供与前台应用相关的控制项。当前为 P3 触控板高亮测试版。按住任一 Option 键，用单指从内置触控板顶部触下并横向移动。浮层可见时对应控件高亮，右侧 ContextBar 图标也会显示选中的控件。松开 Option 即取消。此阶段验证触点和原生输入共存，物理按压执行尚待 P4。

## 安装

在仓库的 Actions 页面打开成功的 **macOS arm64** 运行，下载 **ContextBar-arm64** 产物。解压 Actions 的下载文件，再解压里面的 `ContextBar-arm64.zip`，将 `ContextBar.app` 移至「应用程序」。标签构建将同一个 ZIP 附在 GitHub Release 中。

应用包设置的最低系统版本为 macOS 14，当前 CI 使用 Apple Silicon 的 macOS 27 runner。目标设备为 Apple Silicon MacBook Air，macOS 27.2.1 上的菜单栏和触控板行为需要真机验收。首次启动会显示运行状态。也可以从 ContextBar 状态项选择**Status…**。如显示尚未授权，选择**Open Accessibility Settings…**，在 Accessibility（部分 macOS 27 版本称为 Device Control and Data Access）列表中启用 ContextBar；列表中没有时通过「+」添加「应用程序」中的 ContextBar.app。打开系统设置时状态窗口会收起。授权后从菜单栏重新打开 **Status…**，点击 **Refresh** 查看应用实际读到的权限状态和检查时间。如果辅助功能已开启但按住 Option 时图标没有变化，在 **Status…** 中选择 **Open Input Monitoring…**，在「系统设置 → 隐私与安全性 → 输入监控」中启用当前安装的 ContextBar。列表中没有时，点「+」，选择「应用程序」里的 ContextBar.app，再退出并重新打开。菜单栏的 **Show ContextBar in Finder** 可定位正在运行的应用副本。若设置里的旧授权仍显示开启，但应用读到 Not allowed，可在对应权限页移除旧条目，再通过「+」添加当前安装的 ContextBar.app。ContextBar 只监听修饰键状态变化。顶部区域默认 12%，可从菜单改为 10% 或 11%。应用采用临时代码签名，未进行 Apple 公证，首次打开时可能需要在「系统设置 → 隐私与安全性」中手动允许打开。

## 开发

项目使用 Swift Package Manager 和 AppKit。源码、工作流和打包脚本都在此仓库中。推送分支或提交 PR 后，在 GitHub Actions 的远程 Apple Silicon runner 上检查编译警告、代码签名和 AppKit 启动。在实际 MacBook 上按[硬件验收清单](Docs/HardwareValidation.md)验证菜单栏布局和后续触控板行为。参见[技术调研与验收顺序](Docs/Architecture.md)。

# ContextBar

ContextBar 面向搭载 Apple Silicon 的 MacBook，在 macOS 菜单栏的空白区域提供与前台应用相关的控制项。点击 ContextBar 菜单栏图标可以直接调节音量、切换应用和窗口，以及使用当前应用提供的命令。通过 **Manage Pinned Apps** 添加、排列或移除常用应用。音量、静音和窗口操作会根据真实设备和应用能力显示。

**Show Inline Controls** 控制菜单栏空白区的原生按钮。空间不足时会优先收起次要按钮。带刘海的屏幕上，控制条只在两侧都有可用空间时显示。空间不足时可从 ContextBar 菜单执行动作。无刘海时可使用紧凑控制项。刘海两侧分别布局，连续进度条共用一个进度坐标。按住任一 Option 键，用单指从内置触控板顶部触下并横移，可以预览选中的控件或进度。保持 Option，可以在顶部轻点确认，也可以直接按压触控板。滑动后单纯抬指会结束选择。普通鼠标点击继续透传。也可直接点击或拖动菜单栏内的控件。**Status…** 会保留最近的触摸检测结果。如果系统没有标记物理按压为触控板输入，可打开 **Trackpad Click Compatibility**。兼容模式只在按住 Option 且内置触控板顶部有一个有效触点时处理左键。若顶部触发范围太窄，可在 **Trackpad Top Edge** 中选择 **15%** 或 **20%**。

## 自动控件和实验性进度条

在普通应用中，控制条优先显示可用的应用命令、固定应用和系统工具。识别到媒体场景时，会优先显示设备支持的音量与亮度加减键。也可通过 **Control Strip → System Buttons** 手动使用系统按键。

进度条和系统滑块默认关闭。要试用，请在 ContextBar 菜单的 **Settings… → Experimental** 勾选 **Enable progress bars and sliders**。

从 ContextBar 状态菜单选择 **Preview Timeline**，在有足够空间的带刘海屏幕上检查两段接缝，无刘海时使用单段。拖动屏幕上的进度条可调整预览值。

支持的音乐、播客、视频应用或网页公开了可写的无障碍播放进度滑块时，关闭预览即可显示实际进度，在菜单栏内用鼠标拖动并松开可跳转。两个片段共用进度，跳过屏幕刘海区域。若播放界面在同一个 App 中刚打开，可在 **Status…** 中点击 **Refresh** 重新查找。触控板顶部的 Option 手势可以定位和预览，直接按压跳转。两侧有空间时，离散按钮也会分配到刘海两边。真实设备的按压来源、外接触控设备和正常鼠标点击隔离仍需在目标 MacBook 验收。

在 **Control Strip** 菜单可切换到 **System Buttons**、**Volume Slider** 或 **Brightness Slider**。亮度控件只在可读取亮度的内置屏幕上提供。按下触控板后保持按压横拖，可连续调节两个系统滑块。选择 **Automatic Controls** 恢复前台应用相关的控制条。

浏览器命令优先使用当前窗口可访问的原生工具栏按钮，再使用应用菜单中的同名命令。可用操作随应用、窗口和选中内容变化。**Status…** 的 **Last action** 显示最近一次操作已由应用或设备接受，或未能确认结果。该状态可以帮助区分控件是否收到操作和应用界面是否真的发生变化。

## Edge 网页音视频

将 ContextBar.app 移入「应用程序」后，从常驻菜单选择 **Set Up Edge Media…**。在 Edge 打开 `edge://extensions`，开启 **Developer mode**，点 **Load unpacked**，选择 Finder 显示的 **EdgeMedia** 文件夹，然后重新加载播放页。扩展从网页的音频和视频元素读取播放进度，通过 Edge 的本地消息接口与此 Mac 上的 ContextBar 通信。它只发送时间、时长、播放状态和一个随机播放标识。无固定时长的直播以及网页未公开的播放器不会生成可跳转进度条。

## 安装

在仓库的 Actions 页面打开成功的 **macOS arm64** 运行，下载 **ContextBar-arm64** 产物。解压 Actions 的下载文件，再解压里面的 `ContextBar-arm64.zip`，将 `ContextBar.app` 移至「应用程序」。标签构建将同一个 ZIP 附在 GitHub Release 中。

应用包的最低系统版本为 macOS 14。远程 CI 使用 Apple Silicon 的 macOS 27。安装包采用临时代码签名。首次打开时，macOS 可能要求在「系统设置 → 隐私与安全性」中手动允许。

## 权限检查

1. 从状态菜单选择 **Status…**。点击 **Open Accessibility Settings…** 或 **Open Input Monitoring…** 会收起状态窗口，并直接打开相应的系统设置页。在部分 macOS 27 版本中，辅助功能页称为 **Device Control and Data Access**。
2. 若列表没有 ContextBar，点 **＋** 添加「应用程序」里的 **ContextBar.app**，再开启开关。重新打开 **Status…** 时会自动检查。也可以点 **Refresh**。
3. 如果设置里已开启，但 **Status…** 显示 **Not granted to this copy**，先确认 **Running copy** 是「应用程序」里的新版。如果旧条目仍残留，移除旧条目再重新添加这份应用，接着点 **Restart ContextBar**。不同临时签名构建的授权可能需要重新添加。
4. **Option input verified** 表示 ContextBar 已实际收到 Option 事件。此时可以直接试触控板顶部区域。


## 安装前清理

退出 ContextBar，保留当前应用副本，再在 Mac 的终端运行 `bash Scripts/cleanup-contextbar.sh`，完成后替换应用。脚本只移走 ContextBar 当前用户的缓存和窗口记忆，并重置辅助功能及输入监控。固定应用和偏好设置会保留。加 `--dry-run` 可以先预览，加 `--keep-permissions` 可以只清理缓存和窗口记忆。重置权限后，新版需要重新授权。脚本会先登记能找到的 ContextBar.app。应用在其他位置时，可以用 `--app "/实际路径/ContextBar.app"` 指定解压后的应用。若旧版已移除，可以从「应用程序」里尚未启动的新副本完成清理。

## 开发

项目使用 Swift Package Manager 和 AppKit。源码、工作流和打包脚本都在此仓库中。推送分支或提交 PR 后，在 GitHub Actions 的远程 Apple Silicon runner 上检查编译警告、代码签名和 AppKit 启动。在实际 MacBook 上按[硬件验收清单](Docs/HardwareValidation.md)验证菜单栏布局和后续触控板行为。参见[技术调研与验收顺序](Docs/Architecture.md)。

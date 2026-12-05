# 技术调研与验收顺序

P0 采用 Swift Package Manager 管理一个 AppKit 可执行文件。应用包以 `LSUIElement` 运行，菜单栏状态项提供退出入口。CI 检查 runner 架构和 SDK、以错误级别处理编译警告、打包并验证临时代码签名，随后从 ZIP 解压出来的包启动 AppKit 并验证状态项已创建。

## 分段布局与进度

布局按屏幕可用区域为左右两段分别留出应用菜单和状态项空间。每段保存逻辑起点，逻辑宽度只累加可见部分。按钮按完整宽度分配，连续控件使用同一个进度值分别绘制，指针位于分段间隙时保持上次进度，触控板横坐标直接映射到逻辑宽度。

前台播放器检测仅在布局更新时遍历有限数量的无障碍节点，匹配可写的播放进度滑块。监听滑块值变化并合并刷新。普通指针拖动在松开时写入进度，Option 触控板输入提供位置预览。

## 后续阶段的验证边界

- P1 使用 [AXUIElement](https://developer.apple.com/documentation/applicationservices/axuielement_h) 获取左侧应用菜单范围，结合 AppKit 屏幕几何检测菜单栏位置和刘海区域。右侧状态项边界必须有可信来源。边界不明确或菜单栏不可见时隐藏 [NSPanel](https://developer.apple.com/documentation/appkit/nspanel)。先验证五个固定按钮在不同前台应用、刘海屏及多屏环境下的布局。
- P2 使用公开修饰键事件监听，验证左右 Option、Option 快捷键、唤醒与权限变化。P3 通过独立的 TrackpadInput 模块动态探测内置触控板。按下 Option 时开始监听，松开后注销；遇到多指、缺失符号或不明确的触点布局时取消高亮。触点阶段、顶部坐标方向与真实设备识别仍需真机确认。
- P4 验证按压归属和事件隔离。私有触点回调与系统鼠标事件是独立数据流，输入的设备归属与按下、松开的配对都需要在真机验证。P5 接入具有可用性探测的系统动作。
- P6 使用 NSWorkspace、AXObserver、去抖和有限树遍历更新上下文。P7 验证屏幕锁定、权限恢复、睡眠和功耗。性能指标以真实硬件和空白基线对比为准。

## 参考项目

- [NumPad](https://github.com/alonbl/NumPad)（BSD-3-Clause）演示通过动态加载 MultitouchSupport 获取原始触点并配合事件 tap。动态符号检测只能验证符号存在，触点布局与设备语义仍需真机验证。
- [Ice](https://github.com/jordanbaird/Ice)（GPL-3.0）展示菜单栏布局管理与 macOS 版本适配的复杂性。ContextBar 独立实现几何和降级逻辑。
- [Hammerspoon](https://github.com/Hammerspoon/hammerspoon/blob/master/extensions/eventtap/libeventtap.m)（MIT）的事件 tap 实现供研究回调、禁用与重新启用的行为。
- [Pock](https://github.com/pock/pock)（MIT）提供实体 Touch Bar 的控件组织参考。ContextBar 的显示后端使用 AppKit。
- [GitHub-hosted runner 列表](https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job)列出 `xcode-27` 为 Apple Silicon runner，工作流检查实际系统版本与 SDK。


## Release signing

Release tags can use a Developer ID Application identity without exposing it to pull-request builds. Set the repository Actions secrets `APPLE_DEVELOPER_ID_P12_BASE64` (the exported PKCS#12 certificate and private key, base64-encoded) and `APPLE_DEVELOPER_ID_P12_PASSWORD` (its export password). Teammates can also select an installed Developer ID identity for a local package with `CONTEXTBAR_SIGN_IDENTITY`.

Keep the Apple developer team and bundle identifier the same for subsequent releases. The first switch from an ad-hoc build to a Developer ID build has a new signing identity and may require one new grant. An already Apple-signed installation refuses updates that do not satisfy its installed designated requirement.

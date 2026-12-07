# 上游版本与许可证

| 上游 | 核对版本 | 许可证 | 本仓库参考范围 |
| --- | --- | --- | --- |
| [Poki 固定版本](https://github.com/JosssphZhou/poki/tree/e76bb234fb63b1cc18f78b2376f5a66e5a7a562a) | `e76bb234fb63b1cc18f78b2376f5a66e5a7a562a` | [AGPL-3.0](https://github.com/JosssphZhou/poki/blob/e76bb234fb63b1cc18f78b2376f5a66e5a7a562a/LICENSE) | 参考 `native/ios-app/Poki/History` 的采样与历史边界，`App/InstalledApps.swift` 的安装名单状态，以及 Duo 的布局与侧载文档。 |
| [Beayy 固定版本](https://github.com/hengfengliya/beayy/tree/e4a3642f166a48a3b7aaf6c03088fecf842a9129) | `e4a3642f166a48a3b7aaf6c03088fecf842a9129` | [MIT](https://github.com/hengfengliya/beayy/blob/e4a3642f166a48a3b7aaf6c03088fecf842a9129/LICENSE) | 参考 `ios/Phone/Places.swift` 与 `ios/Shared/Visit.swift` 的命名地点和停留事件。`src-tauri/src/mcp.rs` 当前面向活动和日总结。 |

本仓库采用自行实现的 Swift 代码，上游代码引入范围与上游补丁均为空。Poki 和 Beayy 保持独立更新。Poki 的发布版安装器面向 Poki 发布包。xiavis采用同类开发签名直装流程，由 Xcode 对自己的 App 标识签名。 [Poki 直装流程](https://github.com/JosssphZhou/poki/blob/e76bb234fb63b1cc18f78b2376f5a66e5a7a562a/INSTALL-IPHONE.md)

iOS 27 通知字段与预览行为参考 Apple 和两个应用的作者文档。锁屏、专注模式、隐藏预览和系统锁定 App 的表现可能随设置与 App 改变，实测需保存当次实际提供的字段。 [Apple WWDC26](https://developer.apple.com/videos/play/wwdc2026/310/) · [即见](https://near.mingxi.io/zh-hans/guide/ios27/walkthrough/) · [NotiKeep](https://notikeep.app/en/ios-27-notification-automation/)

[Screenpipe](https://screenpipe.com/) 与 [ScreenSearch](https://github.com/nicolasestrem/screensearch) 留给 Windows 阶段。

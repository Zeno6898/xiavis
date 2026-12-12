# 上游版本与许可证

## Poki

固定源码为 [e76bb234fb63b1cc18f78b2376f5a66e5a7a562a](https://github.com/JosssphZhou/poki/tree/e76bb234fb63b1cc18f78b2376f5a66e5a7a562a)。与许可、归属、静态库补丁、固定依赖和编译脚本一起保留在 [UpstreamPoki](../UpstreamPoki)。完整版由三层合成，保留单独移植文件的来源。见[分层维护说明](Maintenance.md) 和 [Poki.lock.json](../Poki.lock.json)。 [AGPL-3.0](../UpstreamPoki/LICENSE) · [第三方许可](../UpstreamPoki/THIRD_PARTY_NOTICES.md)

| 源码范围 | 沿用与修改 |
| --- | --- |
| `native/ios-app/Poki/History`、`native/launcher` | 沿用本机授权开发连接、AX 采样、变化检测、静止降频、重连、存储和 Senses 界面。增加独立重连和分 App 的来源权限、事实索引、通知与原文查询。 |
| `native/ios-app/Poki/Chat`、`Voice`、`native/codex-voice` | 沿用原界面、模型登录和聊天／语音链路。改为个人助理提示词、待办和受权历史上下文。 |
| `native/ios/PokiCore`、`deploy/cf-relay` | 沿用自管中继、设备签名和客户端授权。App 内仅注册感知与待办工具。 |
| `native/ios-app/Poki/XiaToday`、`XiaEvents` | xiavis 新增的待办、地点、快捷指令通知入口和查询。 |
| `native/ios-app` 工程和小组件 | 改成独立标识、App Group、回调和图标，保留设计与导航。 |

Swift 和 Rust 文件中保留既有命名以便对比上游。按 [Poki 品牌条款](../UpstreamPoki/BRAND.md) 换用独立的图标、头像和启动图。涉及下一次迁移的功能请对照固定提交及这个仓库的原生改动。

## 地点与通知

- [Beayy](https://github.com/hengfengliya/beayy/tree/e4a3642f166a48a3b7aaf6c03088fecf842a9129) 的 `ios/Phone/Places.swift` 和 `ios/Shared/Visit.swift` 提供命名地点、到访和停留关联思路。xiavis 的定位和提醒代码自行实现。 [MIT 许可证](https://github.com/hengfengliya/beayy/blob/e4a3642f166a48a3b7aaf6c03088fecf842a9129/LICENSE)
- 通知动作按 iOS 27 的通知自动化接口实现，参考了 Apple、即见、NotiKeep 的行为描述。 [Apple 指南](https://support.apple.com/en-us/guide/shortcuts/apd932ff833f/10.0/ios/27) · [即见](https://near.mingxi.io/zh-hans/guide/ios27/walkthrough/) · [NotiKeep](https://notikeep.app/en/ios-27-notification-automation/)

### Poki 0.5.3 定向移植

- [本地 TCP 探测](https://github.com/JosssphZhou/poki/commit/01fd76e69e861cd2d17b26c6ea61961a09aca9f9)。后台探测在连通时返回，手动诊断仍可读首包。测试使用静默本机端口。
- [记忆并发保存](https://github.com/JosssphZhou/poki/pull/814)。保留打开编辑页时的内容和锁定快照，提交时检测相同字段的并发更改。
- [合并文字标签的分隔符处理](https://github.com/JosssphZhou/poki/blob/app-0.5.3/native/ios/PokiCore/Sources/PokiCore/Routines.swift#L1558-L1598)。xiavis 在票据字段解析中采用同样思路，保留值里的标点和冲突检查。

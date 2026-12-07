# xiavis

xiavis是个人使用的 iPhone 记录助手。它把授权页面和通知整理到本机，供 Nora 按 App、时间、联系人、关键词或事项只读查询。

## Duo 直装

xiavis使用开发签名侧载。工程 App 标识为 `local.xiaminger.ios`，使用自己的描述文件和沙盒。源码构建使用 iOS 27.1 或更新 SDK，以支持 Duo 内外屏的完整尺寸。

**只有 Windows 时，使用私有仓库的 GitHub Actions 构建 IPA，再在 Windows 上通过 USB 签名安装。** 修改代码和构建都在云端完成。 [Windows 安装与云端维护](Docs/WindowsDeployment.md)

### 有 Mac 时直接安装

1. 在 Mac 的 Xcode 登录用于xiavis的 Apple 账号。用 USB 连接 Duo，解锁手机并完成信任和「开发者模式」。
2. 在源码根目录运行 `xcrun devicectl list devices` 查看已连接设备，用 `xcodebuild -project XiaMingEr.xcodeproj -scheme XiaMingEr -showdestinations` 核对 Duo 硬件 UDID。
3. 运行以下命令，填入自己的团队 ID 和设备 UDID。首次需要注册设备时加 `--register-device`，希望安装完成后开启 App 时加 `--launch`。

   ```bash
   Scripts/install-duo.sh --team TEAM_ID --udid DEVICE_UDID
   ```

也可直接打开 `XiaMingEr.xcodeproj`，在 `Signing & Capabilities` 选团队，然后选 Duo 并运行。免费 Personal Team 的描述文件通常 7 天到期，用同一团队与 App 标识重签安装。 [Apple 开发账号](https://developer.apple.com/help/account/basics/about-your-developer-account/) · [Apple Duo 适配](https://developer.apple.com/iphone-duo/prepare/)

## 手机上试用

- 在「设置 → App 权限」添加 App，并分别开启需要的权限。Zalo 是 `vn.com.vng.zingalo`，微信是 `com.tencent.xin`，信息是 `com.apple.MobileSMS`。也可从 Mac 导出 Duo 的实际安装名单，选择「导入 Duo 安装名单」，保留同步时间与各 App 的开关。真实跨 App 读屏和安装名单自动刷新仍待接入。
- 在 iOS 27 快捷指令选择对指定 App「收到通知」时运行，添加「保存通知到xiavis」。关联通知的 `App → Bundle Identifier`、标题、副标题、正文和日期。知道字段确实是联系人或群聊时，可另外关联发送者和会话。短信可以用「收到信息」触发，将来源设为 `com.apple.MobileSMS`。正文缺失或范围不明时会显示为预览。 [Apple 通知自动化](https://support.apple.com/en-us/guide/shortcuts/apd932ff833f/10.0/ios/27) · [Apple 通信触发](https://support.apple.com/en-us/guide/shortcuts/apdd711f9dff/10.0/ios/27)
- 手动补页可用快捷指令「截屏 → 记住当前页」，把 App 设为每次询问，运行时核对截图来源和会话。局部识别区域可输入从屏幕左上起算的 `x,y,宽,高` 百分比，例如 `10,18,80,60`。只保存识别出的文本和置信度。可给该指令绑定「轻点背面」。 [Apple 快捷指令更新](https://support.apple.com/en-us/149045) · [即见的截屏设置示例](https://near.mingxi.io/zh-hans/guide/ios27/walkthrough/)
- 从一条记录进入「用此记录创建地点待办」。在「待办 → 地点」到现场设置到达提醒，或手动确认到达。系统提醒使用通用文案，回 App 查看待办并标记完成。单纯记录到访的地点会使用系统停留事件。

## Nora 查询

「为 Nora 查询记录」是需要本机身份认证的快捷指令动作，接收和返回 JSON。用户可明确选取需要的结果，交给 Nora 核对或翻译。默认查询返回摘要、提取字段和来源。取原文时再执行 `originals` 或 `conversation`，每次都按 App 当前权限检查。

```json
{"operation":"search","sourceID":"vn.com.vng.zingalo","keyword":"报价","limit":20}
```

`search` 还接受 `from`、`through`（ISO 8601，带时区）、`contact` 和 `item`。`originals` 接受 `recordIDs`。`conversation` 接受 `sourceID`、`conversation` 和可选时间范围。合并后的段落仍保留记录 ID、来源类型、时间和置信度。由 Nora 翻译时按顺序逐句处理，并保留缺段或 OCR 不确定标记。

当前 ChatGPT 对话已能读取这次合成样本的查询结果。Duo 的真实记录通过手机快捷指令向用户返回，当前 Nora 客户端的自动连接仍待联调。 [ChatGPT 自定义连接](https://help.openai.com/en/articles/12584461-connecting-custom-mcp-servers-in-chatgpt)

## 导出 Duo 安装名单

在已连接 Duo 的 Mac 上运行以下两步。用一个新的本地路径代替 `devicectl-apps.json`，转换文件只包含 App 标识、名称和同步时间。把 `duo-apps.json` 送入手机「文件」后，在xiavis导入。

```bash
xcrun devicectl device info apps --device DEVICE_UDID --include-all-apps --json-output devicectl-apps.json
swift run xia-query inventory < devicectl-apps.json > duo-apps.json
```

## 本地验证

```bash
swift test
swift run xia-query demo
```

样本覆盖两页越南语 Zalo 文本、一条咖啡通知、地点与待办。`xia-query read <local-records.json>` 从标准输入读查询 JSON，可查询调用者已能访问的本地库。

- [源码、模拟器和 Duo 验证记录](Docs/Verification.md)
- [上游版本与许可证](Docs/Upstream.md)

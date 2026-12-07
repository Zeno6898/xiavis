# Windows 安装与云端维护

xiavis v0.2.0 在私有仓库使用 GitHub 的 `xcode-27` 构建设备版 IPA，装到 iPhone 后显示为「待办」。在 Windows 端完成独立签名和安装后，可以在 App 里完成配对和连接。Windows 关机时，Codex Cloud 仍可修改代码并提交构建。

## 下载设备构建

在 GitHub 的 Actions 中选择 `Build XiaMingEr Senses unsigned IPA`，对私有分支手动运行。成功后下载 `XiaMingEr-Senses-unsigned-iOS` 并解压。产物保留三天，下载需要仓库读取权限。构建报告 `BUILD.txt` 记录提交、Xcode、iPhoneOS SDK 和版本。编译采用 iPhoneOS 27.1 或更新的 SDK，以支持 Duo 内外屏。未签名 IPA 不含 Apple 证书或描述文件。 [GitHub 私有运行器](https://docs.github.com/en/actions/reference/runners/github-hosted-runners#standard-github-hosted-runners-for-private-repositories) · [下载构建产物](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts)

用 PowerShell 核对 IPA 哈希，输出应与随包的 `.sha256` 文件一致。

```powershell
Get-FileHash .\XiaMingEr-unsigned.ipa -Algorithm SHA256
Get-Content .\XiaMingEr-unsigned.ipa.sha256
```

## 签名与安装

1. 在 Windows 安装 [iloader](https://iloader.app/)。按其文档安装 Apple 的 iTunes 设备支持，用数据线连接并解锁 Duo，完成「信任此电脑」，在 iloader 提示时自行登录签名所用的 Apple 账号。 [iloader 使用说明](https://github.com/nab138/iloader#how-to-use)
2. 在 iloader 选择自己的 Duo，导入 `XiaMingEr-unsigned.ipa`，保留并分别注册随附的 WidgetKit 扩展。项目基准 App ID 是 `local.xiaminger.ios` 和 `local.xiaminger.ios.widgets`。iloader 所用的签名库会加上团队后缀，并让 App 和扩展使用同一个xiavis专用 App Group。手机上实际签名的 ID 需要核对并记录。 [iloader 签名说明](https://iloader.app/)
3. 按手机提示信任开发者并启用开发者模式。打开「待办」，再确认 Poki 可正常打开。检查「待办」的「今天」页面、快捷指令动作和组件。签名工具如果提示吊销证书，先核对它是否被现有 Poki 使用。
4. 此后用同一个签名工具、Apple 账号、团队及实际 App ID 覆盖安装。保留现有安装验证记录是否延续。免费个人签名的描述文件有效期是七天，需要由电脑端再次签名安装。 [Apple Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account/)

[Sideloadly](https://sideloadly.io/) 是另一个 Windows 签名候选。它要求 Apple 网页版 iTunes 和 iCloud。若使用它，先验证签名后主 App 和 WidgetKit 扩展使用同一个xiavis专用 App Group，且快捷指令能看到动作。这两个签名路径都还需在该 Duo 上验证。 [Sideloadly FAQ](https://sideloadly.io/faq)

Poki Setup 的安装、签名和续签使用 Poki 的 App ID 和 App Group，同队伍可能命中现有 Poki。它可以用于下面的配对文件步骤。 [Poki Setup 签名实现](https://github.com/JosssphZhou/poki/blob/e76bb234fb63b1cc18f78b2376f5a66e5a7a562a/desktop/core/src/sign/mod.rs)

## 配对与连接

签名只让 App 在 Duo 上运行。启用已授权的屏幕记录前，在xiavis的设置里完成「本地连接」和「配对此 iPhone」。优先使用 iOS 27 的手机端配对。连接 Wi-Fi，允许xiavis的本地网络权限，在xiavis启动配对并按当次显示的系统提示进入「设置 → 隐私与安全性 → 开发者模式」，核对配对请求与xiavis的当次验证码相符。 [Poki 上游配对机制](https://github.com/JosssphZhou/poki/blob/e76bb234fb63b1cc18f78b2376f5a66e5a7a562a/native/ios-app/README.md#pairing-by-ios-version-and-the-pairing-files-life)

手机端配对不出现时，可以用 Windows 上已安装的 Poki Setup 做一次 USB 配对，只把它返回的本地 `.plist` 用于xiavis。先通过 `phones` 识别 Duo，只向选定设备发起 `pair`。不用带分享参数。

```powershell
$setup = Join-Path $env:LOCALAPPDATA 'Poki Setup\poki-setup.exe'
& $setup phones
& $setup pair --udid '<Duo 的 UDID>'
```

配对动作会尽量复用电脑现有的有效 USB 信任，缺少有效配对时才由你在手机确认「信任」。同一台手机的配对记录有设备访问权限。通过个人受控的本地传输，把返回的文件放到 iPhone「文件」中，然后从xiavis明确选择「导入配对文件」。可用 [JitterbugPair Windows x64](https://github.com/osy/Jitterbug/releases/tag/v1.3.1) 作为另一个 USB 生成工具，Duo 需实测。 [Poki Setup 的 pair 命令](https://github.com/JosssphZhou/poki/blob/e76bb234fb63b1cc18f78b2376f5a66e5a7a562a/desktop/cli/src/main.rs#L435-L447)

本版本的安装包没有独立的 VPN 扩展。先在xiavis检查已获准的本地连接是否可用。如果准备启用另一个 VPN，先核对 Poki 使用的连接，避免中断正在运行的任务。两款 App 同时安装、开发服务能否交接和屏幕记录能否恢复，需要在 Duo 分别测量。 [上游连接和签名说明](https://github.com/JosssphZhou/poki/blob/e76bb234fb63b1cc18f78b2376f5a66e5a7a562a/native/ios-app/README.md#loopback-choices)

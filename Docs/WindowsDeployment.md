# Windows 安装与云端维护

源码开发在 Codex Cloud 运行，Git 仓库保存在当前云工作区的 `/workspace/XiaMingEr`。把代码推到你个人账号下的 GitHub **Private** 仓库，并授权 Codex 访问该仓库后，后续聊天即可从远端取代码、修改和检查。Windows 关机时，云端的源码工作和 GitHub Actions 构建都可以继续。

## 云端构建

在私有仓库的 Actions 中，手动运行 `Build unsigned iOS IPA`。工作流使用 GitHub 托管的 `xcode-27` runner，检查用于 Duo 的 iPhoneOS SDK 至少为 27.1。构建成功后，在运行详情的 Artifacts 下载未签名 IPA 和 SHA-256 文件。构建无需提供 Apple 账号、证书或描述文件。GitHub Actions 用量按你的账号计划计入，产物保留三天，下载需要登录并有仓库读取权限。 [私有仓库的标准 runner](https://docs.github.com/en/actions/reference/runners/github-hosted-runners#standard-github-hosted-runners-for-private-repositories) · [产物下载权限](https://docs.github.com/en/actions/managing-workflow-runs-and-deployments/managing-workflow-runs/downloading-workflow-artifacts)

## 在 Windows 给 Duo 安装

1. 下载并解压 Actions 产物。可用 PowerShell 的 `Get-FileHash .\XiaMingEr-unsigned.ipa -Algorithm SHA256` 核对随包 SHA-256。
2. 使用 [Sideloadly 官方 Windows 安装包](https://sideloadly.io/)。按工具说明安装从 Apple 网站下载的 iTunes 和 iCloud，解锁 Duo、用数据线连接并接受电脑信任提示。
3. 在 Windows 的 Sideloadly 中选中 Duo 和xiavis的 IPA，用自己的 Apple 账号进行开发签名。按手机提示完成开发者模式，启动xiavis，核对快捷指令动作和本机数据权限。
4. 首次成功后记录签名账号及安装后的实际 App 标识。升级和续签时保持这两项一致，并用安装覆盖验证本机记录是否保留。免费个人签名通常约 7 天需要续签。Windows 本地续签需要签名工具可用。若工具要求撤销现有证书，先核对证书是否也在给 Poki 签名。 [Apple Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account/) · [Sideloadly 签名说明](https://sideloadly.io/)

Sideloadly 声明支持 Windows 和 iOS 27。xiavis在 Duo 上的首次安装、快捷指令后台运行和保留数据的覆盖更新仍待验证。首次验收需要 Windows 开机并连接 Duo。代码改动和出包可在你开机前完成。

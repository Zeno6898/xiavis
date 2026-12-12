# xiavis

一个私用的 iPhone App。首页「今天」可以用文字或听写新增待办，勾选完成后划线。原有 Poki 的感知、记忆、聊天、语音和设置入口沿用原生界面。

## 0.3.1 完整版和 Poki 实验版

已有待办、地点和行程请使用完整版。新版增加微信和 Zalo 分项采集时间、跨会话去重保护、机票值机柜台和独立原文身份验证。另有基于 Poki 0.5.4 Beta 1 的 **xiavis Lab**，用于验证新版原生控机期间的聊天感知和本机待办提炼。两者有独立的安装标识、数据库和授权规则。详见[版本选择、构建和验证](Docs/Poki054.md)。

## 安装到 Duo

仓库保持私密。用 GitHub Actions 的 **Build xiavis preview** 构建，然后在 Windows 上用自己的 Apple 开发签名经 USB 安装。工程标识为 `local.xiaminger.ios`，主屏幕名称为「xiavis」。首次安装及更新详情见 [Windows 安装](Docs/WindowsDeployment.md)。

「今天」可以先试用。要试跨 App 读屏，在「更多 → 设置 → Setup」完成开发者模式、本机连接和设备配对。然后回「感知」打开屏幕历史并给测试 App 授权。配对文件属于设备凭据，请保存在自己的设备上。

## 日常用法

- 「今天 → 添加待办」可直接输入或听写，确认标题、时间和地点后保存。聊天里也可用「添加待办：给客户发报价」直接新增。
- 「更多 → 感知」保留 Poki 的后台无障碍文本采样、变化后补读、本地时间线和 Apple Local／Qwen 模型入口。按 App 打开读页面、收通知及允许查询摘要或原文。
- 在 iOS 27「快捷指令 → 自动化 → 收到通知」选择一个 App，接入「保存通知到 xiavis」动作。将触发器给出的来源 Bundle ID、标题、正文和时间分别传给动作。系统只交给动作预览时，按预览保存。短信可使用「收到信息」触发。 [Apple 通知自动化](https://support.apple.com/en-us/guide/shortcuts/apd932ff833f/10.0/ios/27)
- 「更多 → 地点」可给停留地点命名。编辑待办时可选择提醒时间或已命名地点。一件事项的定时与到达提醒共用同一条完成记录。

## ChatGPT 连接

在「设置 → 外部智能体」填写专用 HTTPS 中继，再为外部智能体生成可撤销的 MCP 地址。中继使用 [随源码保留的 Poki Cloudflare relay](UpstreamPoki/deploy/cf-relay)。要使用手机内的 xiavis 助手 聊天和语音，仍可沿用原来的模型账户及设置。

| MCP 工具 | 返回 |
| --- | --- |
| `status` | 查看摘要、原文、待办读写的授权状态 |
| `screen_history` / `screen_summaries` | 按 App、时间、关键词查授权摘要和结构化字段，返回时间、来源类型和记录 ID |
| `screen_originals` | 按记录 ID 分页取已授权的逐段原文 |
| `today_todos` | 今日、逾期和今天完成的待办 |
| `create_todo` | 用幂等编号写入手机待办，可选时间、地点 ID 和来源记录 ID |

外部摘要与原文权限按 App 分开。读取待办与新增待办也分别授权，默认关闭。从同台 iPhone 切到 ChatGPT 前，可在该 App 的原文权限页验证身份并授予十分钟访问，锁屏或到期会关闭。原文仍经本机分享审核。ChatGPT 自定义 MCP 的移动端入口、语音及写入支持需要在用户账户实测。 [ChatGPT 自定义连接](https://help.openai.com/en/articles/12584461-connecting-custom-mcp-servers-in-chatgpt)

- [上游版本、授权和实际引入范围](Docs/Upstream.md)
- [源码、构建和 Duo 验证记录](Docs/Verification.md)

## 行程预览

从「地点」关联已确认票据和启用了到达事件的车站或机场。匹配行程时间时只提醒一次；详情显示票面字段及来源。实时更新以航空公司或铁路为准。

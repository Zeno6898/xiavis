# Xiavis 与 Poki 0.5.4 Beta 1

2026-12-12 · 私有预览

## 安装选择

已有待办、地点和行程的 Duo 继续使用完整版。想验证新版 Poki 的微信首屏和任务期间的感知，可以单独试用 xiavis Lab。两者有独立的安装身份、存储和权限，无法互读对方的数据。没有对现有设备执行安装、重新配对、修改中继或自动开启采集。

| 能力 | xiavis 0.3.1 完整版 | xiavis Lab |
| --- | --- | --- |
| 上游 | 原有定制工程，移入新版感知修复 | [Poki 0.5.4 Beta 1，build 3043](https://github.com/JosssphZhou/poki/releases/tag/app-0.5.4-beta.1) 加独立补丁 |
| 入口 | 今天、感知、地点、行程 | Poki 感知里的「今天」 |
| 待办 | 原有 XiaToday/today.json，保留手动事项和已确认的提醒 | Today/tasks.json，未确认的候选仅在内存中 |
| 外部工具 | 摘要、临时授权原文、待办读写，禁止控机 | 沿用 Poki 的控机与分享权限，不提供完整版待办工具 |
| 设备版标识 | `local.xiaminger.ios` | `local.xiaminger.ios.beta` |
| URL 协议 | `xiaminger` | `xiavisbeta` |
| App Group | `group.local.xiaminger.ios` | `group.local.xiaminger.ios.beta` |

两个 App 同时占用本机开发连接的行为尚未实测。测试时一次只开一个采集器，保留原有 VPN、配对、签名和自建中继设置。Lab 的网页回调和扫码配对仍需在实际设备核对。Lab 沿用上游的分享路径，连接外部模型可能发送画面或文字。仅从现有读屏复用文字的环节不会新增截图请求。

## 完整版改动

- 打开「感知 → 微信与 Zalo」，分别查看今天最后一条已保存的页面文字和通知的时间。状态只查本机时间戳。菜单、预览和局部页面都可能被记录，时间只代表有数据。
- 邀约按 App 和会话区分。同地点、同时间的两个人各自保留。历史记录无法还原联系人时需要核对。系统没有提供稳定会话 ID，同一 App 中的同名联系人仍可能混淆。长聊天的跨页重叠只作为提示，原文保留。
- 新入库的单条已确认机票支持中文、越南语和英语，识别航班号、航站楼、值机柜台和登机口。摘要省略姓名、座位和订座编号。存在多段、取消或字段冲突时，不猜测缺失信息。历史摘要未批量重建，票面字段不代表实时动态。
- 分 App 读页面时保留原有包含或排除模式。临时原文授权需在前台通过独立系统验证。切到 ChatGPT 继续有效，锁屏、关掉该 App 的原文权限或十分钟到期后撤销。摘要和待办权限仍独立。
- 清理过期记录时，阻止在途摘要写回并更新界面。仅剩摘要或观察日志也可以清空。取消连接探测即停止轮询。网络或服务器错误不再被记作一天内查不到 App。
- 外部查询单条摘要过大时，仍返回来源 ID、主题和 `truncated: true`；只能在获准后按来源取原文。分页继续使用相同条件和 `next_cursor`。

## Lab 验证目标

Lab 固定在 [794f232](https://github.com/JosssphZhou/poki/tree/794f2325079e43cf5602d40ab9d2987803773634)，旧的 0.5.3 补丁仅作存档。使用新版本的原生智能体时，常规后台感知会让出连接。Lab 在已开启屏幕历史、采集正在运行且允许对应 App 时，复用本次已读取的可见无障碍文字。跳过缓存结果、分屏不确定来源、弹窗、密码框、截图识别文本和命中敏感规则的记录。规则不能识别所有敏感内容。微信与 Zalo 在全新安装时默认排除。

本地模型生成的候选需要原文证据。打开「今天」核对日期、时间和地点，确认后才持久保存。没有本地模型时会说明原因。界面只检查近期有限范围，不能当作全量消息同步。上游的微信提速数据没有在这台 Duo 复测，也没有证据表明 Zalo 或折叠外屏同样提速。

## 构建与复核

在私有仓库的 Build xiavis preview 工作流选择本分支。默认 `full` 走完整工程，`lab` 走独立上游工作树。完整版所在机器缺少 Duo 模拟器时，构建记录会写明未运行，届时只能核对未签名设备包。任何 IPA 仍须用自己的签名安装。保留 `UpstreamPoki/LICENSE`、第三方声明及上游版权信息。

用一次性工作树复现 Lab 源码准备步骤。脚本要求上游固定提交，并会改动该工作树。

```bash
git clone --depth 1 --branch app-0.5.4-beta.1 https://github.com/JosssphZhou/poki.git ../xiavis-lab
python3 PokiHistoryPreview/prepare.py ../xiavis-lab
swift test --package-path ../xiavis-lab/native/ios/PokiCore --filter 'ForegroundHistoryTests|PerformanceContractTests|LookDoTests'
swift test --package-path UpstreamPoki/native/ios/PokiCore --filter 'MemoryPagesTests|XiaAccessTests'
swift test
```

## 真机验收

1. 同一签名升级完整版后，核对手动待办、地点、行程和提醒。Lab 安装后检查图标、深链及存储独立。
2. 用测试联系人在两个 App 各留一条同地点同时间的邀约，再试同会话通知与页面重复出现。检查来源、相对日期和去重。
3. 在普通首页、Duo 外屏和分屏各做一次读屏。记录首条可用文字耗时、重复或漏读和网络切换后恢复情况。只在本人授权的测试会话中验证。
4. 测试临时授权取消、切后台、撤销、锁屏及十分钟到期。确认外部查询的在途结果不会在撤销后继续返回。关闭采集后检查记录不再增加。
5. 用合成机票测试冲突登机口和取消信息。确认未开启额外采集或共享。对照手机正常使用时的能耗和温度。

## 本地构建与离线复核

以下命令在私有仓库根目录执行，使用当前 Git 提交中的完整版工程，Lab 会另取已锁定的上游版本。源码检查不需要 GitHub Actions 配额。首次获取上游和依赖仍需联网。

```bash
bash Scripts/build-xiavis.sh full --check
bash Scripts/build-xiavis.sh lab --check
```

去掉 `--check` 会在 Mac 上构建设备版，需要 Xcode 与 iPhoneOS 27.1 或更新的 SDK、Metal 工具链、XcodeGen、Python 3 和 Rust stable。脚本使用临时目录，输出到仓库下 `build/xiavis-版本类型-构建号/`，含未签名 IPA、SHA256SUMS、签名所需的授权配置和构建记录。不读取 Apple 账号，不自动安装，不运行 Duo 模拟器。源码检查仅覆盖 Swift 包测试及 Swift 语法。独立 App 的界面与硬件能力仍需 Xcode 和实机验证。

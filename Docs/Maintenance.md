# xiavis 分层维护

## 日常更新

Windows 双击 [check-poki.cmd](../Scripts/check-poki.cmd)。其他系统在源码根目录执行 `python3 Scripts/check_poki.py`。需要 Python 3.10+、Git 和网络。脚本向 GitHub 查询 Poki 的正式版、Beta 和预览版，在临时目录做三方比较，报告写入 `build/reviews`。本机代码不上传，脚本不修改工程，不触发构建。可用 `--source` 指定已交付的源码 ZIP。

| 目录 | 保存内容 | 更新方式 |
| --- | --- | --- |
| [UpstreamPoki](../UpstreamPoki) | 直接沿用的上游文件，包含许可和第三方声明 | 按来源和文件哈希核对，整文件更新 |
| [Integration](../Integration) | 既有上游逻辑又有本地改动的文件，例如感知、对话、配置和中继 | 以原始对象、本地版本和目标版本做三方对照，逐项保留授权与数据边界 |
| [Xiavis](../Xiavis) | 今日待办、地点、行程、来源权限等独立功能、品牌素材和专用测试 | 保留实现，按新接口调整 |
| [PokiHistoryPreview](../PokiHistoryPreview) | 独立的 Lab 补丁和准备脚本 | 单独固定版本，在一次性目录试用 |

同一相对路径仅出现一次。根目录的 App、Sources 和 Tests 保留原型与数据包。完整版使用三个目录合成的 iOS 工程。不要直接在合成目录编辑。

### 引入新版的顺序

1. 读报告。先确认上游移动或删除的文件，再核对新增依赖和双方都有改动的文件。检查的文本冲突数不代表实际需要改动的功能数。
2. 只接纳审查过的更新。在 [Poki.lock.json](../Poki.lock.json) 记录基础提交、例外来源和上游原始文件的 Git 对象编号。部分移植保留原始基线，避免下次对比漏掉尚未采纳的差异。同步更新可执行文件和必需文件清单。
3. 在完整源码目录运行以下检查。使用新的输出目录，脚本会拒绝覆盖已有内容。解压包执行第一步时改用 `python3 Scripts/check_public.py --folder`。预览和中继测试推荐 Node 24。

```sh
python3 Scripts/check_public.py --history
python3 Scripts/poki_layers.py --output build/check-source
python3 Scripts/check-xiavis-history.py
node Scripts/check-xiavis-walkthrough.js
node --test build/check-source/deploy/cf-relay/test/xiavis-offline.mjs
```

4. 复核 [真机清单](Verification.md)，确认是否准备进行下一次手动构建。使用 [AGPL-3.0](../UpstreamPoki/LICENSE) 和 [品牌条款](../UpstreamPoki/BRAND.md)，保留原始归属与第三方声明。

## 本轮移植范围

参考 [Poki 0.5.5 预览版 3046](https://github.com/JosssphZhou/poki/tree/5d37f720f30e091bc5b706adba455b40791a378f)，保留现有独立应用标识及本机数据。改动覆盖输入法候选和草稿保护、长对话与搜索定位、附件缩略图、应用列表过期判断、图标更新、交互式读屏遇到密集列表时的降级，以及中继长连接状态复用。中继独立于应用发布。原地更新需保留签名密钥、现有域名、绑定、配额及设备身份。新建客户端授权要求手机端确认，部署后用临时身份验证拒绝和允许两条路径。后台感知仍走原有采样链路，没有扩大读屏范围、外部授权或自动解锁能力。

## Duo 兼容窗口与慢页面

兼容窗口部分移植自 [WatsonHS 的 Poki PR 786](https://github.com/JosssphZhou/poki/pull/786/commits/e61da18e5718f20a3af8d89459a04819e3f28a4f)。保留主工程原始基线，变更放在 Integration。升级时同时对照原生显示确认、PokiCore 坐标处理、敏感动作保护和模拟器用例。

- 后台感知使用独立的 HistoryBridge。连接仍在且首次快照超时时，等页面稳定后重新检查前台和授权。连续失败时降低频率，不把超时计为一次成功采集。
- 交互式读屏对复杂列表按顺序取元素和截图。只允许有时间上限的重新读取，屏幕失去确认时清除旧图片和引用。375 × 667 兼容窗口必须核实窗口和实际面板，应用本地坐标不能直接用于点击。
- 完整构建会运行 PokiCore 的读屏回归测试。具备 Duo 模拟器时还会运行原生面板测试。模拟器测试不能代替第三方应用的真机验证。
- 独立 Poki 使用自己的运行时代码。xiavis 的外部智能体和语音权限保持不变，跳转不会给另一个应用安装补丁。

## 公开仓库边界

公开的日志、缓存和下载文件都按可被他人查看处理。不要提交账号、私人邮箱、聊天记录、位置、签名材料、配对文件、带令牌的中继地址或设备诊断。使用 GitHub 的隐私邮箱提交，开启密钥扫描和推送保护。提交前人工审查差异，模式扫描无法识别所有个人信息。历史清理后从当前主分支重新同步，避免把未经清理的分支合入。工作流只接受原公开仓库主分支的手动操作。工作流文件及依赖的变更应单独审查。

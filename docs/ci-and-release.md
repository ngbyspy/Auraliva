# Auraliva 云端测试与构建

Auraliva 使用项目仓库 [ngbyspy/Auraliva](https://github.com/ngbyspy/Auraliva) 的 `develop` 分支。Windows 只做编辑、Git 操作和工具检查。IPA 由 GitHub 托管的 `xcode-27` 执行机生成。推送、PR 和定时器均不会启动任务。

## 打包与安装

1. 打开 [Auraliva IPA](https://github.com/ngbyspy/Auraliva/actions/workflows/ipa.yml)，选择 **Run workflow** 和已推送的分支。
2. 默认使用 `standard`。只有需要隔离高风险改动时才选 `dev`。每次任务只生成一个版本。
3. 任务成功后，在该次运行页的 **Artifacts** 下载对应压缩包，解压得到 IPA 和 `SHA256SUMS.txt`。产物配置为保留 14 天。公开仓库的任务日志对外可见，登录 GitHub 的用户可以下载未过期的产物。[对应源码、依赖和许可](source.md)按构建提交查找。
4. 用 Windows 上的 Sideloadly 给 IPA 签名，再安装到 iPad。日常升级应沿用相同的签名身份及签名后标识。两版并装时应保留不同的标识。首次安装不会自动继承原项目的沙盒。

| 渠道 | 未签名 Bundle ID | 图标资源 | 文件名示例 |
| --- | --- | --- | --- |
| 正式和日常 | `com.spy.auraliva` | `AppIcon` | `Auraliva-0.5.0-build1.ipa` |
| 高风险测试 | `com.spy.auraliva.dev` | `AppIconDev` | `Auraliva-Dev-0.5.0-build2.ipa` |

两版使用同一个 `Auraliva` 工程和 Scheme，应用名称相同。版本号来自 [project.yml](../project.yml) 的 `MARKETING_VERSION`。Dev 对照分支使用分支末尾的构建号，如 `build/auraliva-dev-9.3` 使用 `9.3`，`build/auraliva-dev-10` 使用 `10`。其余构建号取 GitHub 工作流的运行序号，同一次任务的第二次尝试会追加 `.2`，便于区分下载文件。

[IPA 工作流](../.github/workflows/ipa.yml) 先运行静态检查和工具测试，再通过 XcodeGen 生成工程，使用 Xcode 27 编译 Release 真机目标，禁用签名。打包脚本检查名称、标识、图标、版本、设备族、后台音频、arm64 和压缩包结构，将 [MIT 授权](../LICENSE) 与 FrontAM 的来源声明、许可全文随包保存。打包时检查两份 LNPopup 许可是否齐全。构建摘要和 IPA 内的 `Payload/Auraliva.app/SOURCE.txt` 都提供本次提交的源码和依赖链接。工作流只有仓库内容读取权限，不创建 Release、标签或安装源，不回写分支。GitHub 无需签名证书和 Apple ID。

## 命令行入口

通过 GitHub CLI 登录有仓库权限的账号后，可用 [ship.py](../tools/ship.py) 提交任务。工具会核对工作区和远端分支。IPA 提交后即结束，不轮询或自动下载。

| 目的 | 命令 |
| --- | --- |
| 本机检查和 Python 工具测试 | `uv run --locked tools/ship.py check` |
| 正式和日常 IPA | `uv run --locked tools/ship.py ipa` |
| 高风险测试 IPA | `uv run --locked tools/ship.py ipa --channel dev` |
| 全量单元及界面测试（需用户明确要求） | `uv run --locked tools/ship.py test --full` |
| 指定测试类 | `uv run --locked tools/ship.py test --only AuralivaTests/PlaybackQueueTests` |
| 只做云端静态检查和工具测试 | `uv run --locked tools/ship.py test` |

## 测试和验收

[Minidisc 体验包](../.github/workflows/minidisc.yml)仅手动运行，固定检出公开仓库的 b5bc777 版本，沿用自己的 iPhone 设备族和 iOS 26.1 部署目标。该工作流独立检出 Minidisc，见[源码及声明](source.md#minidisc)。重签安装后，CarPlay 和 Siri 可能因缺少授权而不可用。

[Auraliva CI](https://github.com/ngbyspy/Auraliva/actions/workflows/ci.yml) 单独手动运行 iOS 27 iPhone 模拟器测试。全量测试默认不执行，只有明确勾选 `full` 才会运行全部单元和界面测试。只跑指定测试时保持 `full` 关闭，将 `Target/Class[/method]` 填到 `only`，多个选择器用空格分隔。`full` 未勾选且 `only` 为空时，只执行静态检查和 Python 工具测试，并在任务摘要中明确提示，不运行模拟器测试。测试结果、日志及截图作为测试任务的产物保存。可用 [select_tests.py](../tools/select_tests.py) 根据变更路径获取选测建议；选测结果中的 `recommend_full` 只是建议，工具不会自动提交全量 CI。

定向验证每次只提交一个小批次。单元测试按相关类或方法分组，界面测试按类或少量方法分组。`ship.py` 和云端测试计划都会拒绝同一批混合两个目标。先看当前作业和 `Run selected tests (verify only)` 步骤的结果，通过后再发下一批。步骤失败立即查日志，卡住时及时取消。

XcodeGen 使用 [project.frontam.yml](../project.frontam.yml) 生成工程。该文件通过 `include` 继承 [project.yml](../project.yml) 的 Scheme。定向单元测试用 `Auraliva-Unit`，定向界面测试用 `Auraliva-UI`，两者都构建应用和各自的测试包。`-only-testing` 再限定用例。明确授权的全量测试与独立 IPA 构建仍使用 `Auraliva`。

每批从准备开始计时，按 28 分钟计算剩余预算。模拟器启动和就绪检查共用 8 分钟上限，`xcodebuild test` 使用剩余预算且最多 24 分钟。若超时，先请求 Xcode 中断，最多留 15 秒写出结果，再强制清理。测试步骤上限 29 分钟。超时、零项通过或有失败都不能作为通过凭据。

测试失败后，工作流也会按顺序尝试两次独立上传。整个作业上限 38 分钟，除测试和两次上传外，为启动和收尾合计预留 3 分钟。

| 产物 | 上限 | 排查内容 |
| --- | --- | --- |
| `auraliva-test-<run_id>` | 2 分钟 | 先看 `Verification.log` 的准备、运行命令、时限及错误，再查 `.ship/plan.json` 和 `TestResults.log` 或 `UIResults.log`。成功时有 `.ship/proof.json`。 |
| `auraliva-xcresult-<run_id>` | 4 分钟 | 已生成的 `TestResults.xcresult`、`build/UIResults.xcresult`、界面截图和 `AppLog.log`。提前中断时结果包可能缺失或不完整。 |

两个产物独立保存。执行机失联或作业被强制终止仍可能导致上传失败，不能据此推定用例结果。

Auraliva 从 0.5.0 开始要求 iOS / iPadOS 27.0，保留 iPhone、iPad 两种设备族。打包任务不运行 XCTest，IPA 工作流与模拟器 CI 相互独立，提交 IPA 不会触发全量测试。iPadOS 27 真机布局、图标裁切和实际播放需要独立验收，见[真机检查](device-verification.md)和[适配计划](auraliva-phase-one.md)。

## 测试范围

全量 CI 默认不执行。提交全量 CI 前必须获得用户针对该次任务的明确授权；要求修改功能、修复问题、提交编译、发布正式版、合并分支或按照协议发布，不等于授权执行全量 CI。

- 文档、许可证、README、鸣谢和更新日志只做静态检查与 Python 工具测试，不运行模拟器测试。
- 版本号、构建号、打包文件名、许可证复制、IPA 压缩和校验、发布说明运行相关 Python 工具测试与静态检查，不运行应用单元测试及 UI 测试。
- 图标、翻译、文字、颜色和简单布局做资源检查及必要的针对性测试，不默认执行全量 CI。
- 播放器动画、手势、弹簧参数、搜索栏、设置项和一般功能修改按实际影响选择相关测试，优先低成本、针对性验证，不因涉及播放器就升级为全量 CI。
- 一般业务逻辑修复优先运行相关单元测试及回归测试，必要时运行指定 UI 测试。
- 播放引擎大规模重构、数据库迁移、底层架构调整或可能影响整个应用的工程配置可以建议全量 CI，但必须说明原因并等待用户明确同意。
- 修改测试框架、CI 工具和选测机制优先通过 Python 工具测试、模拟输入和静态检查验证，不因修改 CI 工具本身就强制运行全量 CI。
- 未知或无法判断影响范围的改动必须说明风险并提供建议，不直接自动升级为全量 CI。

## Dev 转正式版

Dev 已经通过测试或真机验收的功能原样合入正式版时复用已有验证结果，不因切换分支、合并提交、提升版本号、修改 CHANGELOG、修改 Bundle ID 或切换正式版图标而重复执行全量测试。转正式版前检查实际代码差异；合并冲突导致业务代码变化或正式版与 Dev 存在实际功能差异时，只验证变化部分。用户真机验收与自动化测试必须分别如实记录，不得把真机验收写成自动化测试通过。用户确认 Dev 转正后，可以直接完成合并和正式 IPA 提交，不要求重新走一遍完整 Dev 测试流程。

## CI 与 IPA

模拟器 CI 与 IPA 打包相互独立，提交 IPA 不会自动触发全量 CI。GitHub 执行机失联、网络异常或额度不足等 CI 环境故障必须与应用代码故障分开记录；未经授权不得重复提交全量 CI。禁止通过删除测试、放宽断言或增加超时时间伪造通过。

## Dev 版动画诊断

在 Dev 版选择「资料库 → 更多（…）→ 设置 → 动画诊断」，点「开始 30 秒采样」。退出设置页，展开和收起播放页三次，切歌后再试一次。回到原处可提前停止，离开前台也会停止。报告只保留在内存，可长按选取文本。下次采样会清除上次结果。正式版 IPA 不编译诊断代码，模拟器测试会编入该模块。

比较两个版本时使用同一曲目、窗口宽度和系统显示设置。首次打开和封面缓存预热后的数值建议分开记录。

| 字段 | 如何理解 |
| --- | --- |
| DisplayLink P95 和最大间隔 | 采样期间显示回调间隔的第 95 百分位和最大值，包含打开设置等操作。无法直接测量 GPU 实际呈现帧数 |
| 长间隔 | 超过相邻两个目标刷新周期中较长值的 1.5 倍的间隔。可变刷新率也可能影响结果 |
| FrontAM 状态切换 | 记录弹出状态从关到开、从开到关的次数。不能据此判断动画完成时间。录屏用于检查背景、封面落点和缩放连续性 |
| 旧版展开与收起 | UIKit 转场开始到动画完成的次数、均值和最大值，取消的转场不计入。手指保持拖动的时间不计入 |
| 封面解码 | 未命中图像缓存后执行解码的次数、均值和最大值，包含并发任务 |
| 旧版播放页 body 求值 | SwiftUI 执行 NowPlayingView.body 的次数，可能和实际绘制次数不同 |
| 内存 | 采样开始和结束时进程的物理内存占用，单位为 MiB。系统查询失败时省略 |

# Auraliva 自动化开发约定

## Auraliva 项目约定

- 正式版 0.5.5（`auraliva-v0.5.5`）包含已验收的 Dev Build 38（`10cee62`）的全部功能。后续开发从包含 0.5.5 的最新 `develop` 创建分支。
- 正式版 0.5.4（`auraliva-v0.5.4`）包含已验收的 Dev Build 23（`816c404`）的全部功能。
- 正式版 0.5.3（`auraliva-v0.5.3`）包含 Dev Build 21（`056f41d`）的全部改动。
- 正式版 0.5.2 对应 [standard 构建 52520474808](https://github.com/ngbyspy/Auraliva/actions/runs/52520474808) 和 Git 标签 `auraliva-v0.5.2`（`716b89d`）。该构建的工程和分支当时标为 0.5.1，详见[历史 IPA](docs/source.md#历史-ipa)。
- 本机为 Windows。Auraliva 的 IPA 只允许在项目自己的 GitHub Actions macOS 执行机上编译和打包。本机仅做代码编辑、Git 操作、静态检查和 Python 工具测试，不尝试本地 iOS 构建。
- 应用名称为 Auraliva。自 0.5.0 起最低支持 iOS / iPadOS 27.0，使用 Xcode 27。保留英文并提供简体中文，计划提供「跟随系统 / 简体中文 / English」选择。中文用词以 iPad 上 Apple Music 的简体中文界面为准。遇到无法核实的译名，写明页面、打开路径和待核对的操作，请用户在实机查看。
- 自用正式版和日常开发版共用 `com.spy.auraliva` 和 `docs/assets/Auraliva.png`。仅高风险测试版使用 `com.spy.auraliva.dev` 和右下带大号斜体 dev 的 `docs/assets/Auraliva-Dev.png`。保留用户原图，不重新绘制。工程使用 1024 × 1024 的 `AppIcon` 与 `AppIconDev`。
- 两种真机 IPA 默认均用 Release。排障先分析现有证据，再用优化构建做 Profile 性能分析，仅当两者都无法定位时才考虑 Debug。IPA 文件名包含用途、版本号和构建号。
- 冷启动直接进入可用内容，不增加品牌开屏、倒计时或人为等待。系统启动画面应与首屏自然衔接。
- GitHub Actions 只产出未签名 IPA，用户使用 Sideloadly 自行签名安装。无需云端签名证书、Apple ID 或 AltStore 安装源。上游的开发版、预览、安装源和发布规则仅供参考。
- 项目仓库为 `ngbyspy/Auraliva`，开发分支为 `develop`。`tools/ship.py` 只向该仓库发起任务。保留 `upstream` 以拉取原版，切勿向上游推送代码或发起任务。测试与打包仅手动触发。
- 提交 IPA 构建后只报告提交情况，不监控、不轮询、不抓日志、不下载产物，等待用户反馈。
- 2026-12-31 用户明确确认：旧版迷你播放器不再开发，也不再实际使用；用户始终使用新版 FrontAM。后续播放器开发、修复和验收 MUST 只针对新版 FrontAM；旧版路径代码 MAY 保留用于兼容，MUST NOT 为其新增功能或让它阻塞新版验收。

## Auraliva 开发与测试

适用于整个仓库。测试与发布流程见 [云端测试与构建](docs/ci-and-release.md)，界面规范见 [docs/ios-ui-spec.md](docs/ios-ui-spec.md)。

本仓库约定文档中的 MUST、MUST NOT、SHOULD、SHOULD NOT、MAY 按 RFC 2119 与 RFC 8174 解释，且仅在以全大写出现时具有该含义。

## 全量 CI 授权（最高优先级）

- 全量 CI 默认 MUST NOT 执行。任何助手在提交全量 CI 前，MUST 获得用户针对该次任务的明确授权。
- 用户要求「修改功能」「修复问题」「提交编译」「发布正式版」「合并分支」「按照协议发布」等，MUST NOT 视为授权执行全量 CI。
- MUST NOT 擅自将全量 CI 作为合并、发布或打包的强制前置条件，MUST NOT 通过后台任务、自动重试或其他工作流绕过授权。
- 未经用户针对该次任务明确授权 MUST NOT 重复提交全量 CI。
- 模拟器 CI 与 IPA 打包 MUST 保持独立；提交 IPA MUST NOT 自动触发全量 CI。
- 测试环境故障（GitHub 执行机失联、网络异常、额度不足等）MUST 与应用代码故障分开记录，MUST NOT 直接认定为应用代码故障。
- MUST NOT 通过删除测试、放宽断言、增加超时时间等方式伪造测试通过。已知真实业务测试失败 MUST 如实报告，MUST NOT 隐瞒。

## 测试范围

根据实际改动影响范围决定验证方式：

1. 文档、许可证、README、鸣谢、更新日志：MUST 只做静态检查和 Python 工具测试，MUST NOT 运行模拟器测试。
2. 版本号、构建号、打包文件名、许可证复制、IPA 压缩和校验、发布说明：MUST 运行相关 Python 工具测试和静态检查，MUST NOT 运行应用单元测试及 UI 测试。
3. 图标、翻译、文字、颜色、简单布局：MUST 做资源检查和必要的针对性测试，MUST NOT 默认执行全量 CI。
4. 播放器动画、手势、弹簧参数、搜索栏、设置项、一般功能修改：MUST 根据实际影响选择相关测试，优先使用低成本、针对性验证，MUST NOT 仅因涉及播放器就升级为全量 CI。
5. 一般业务逻辑修复：SHOULD 优先运行相关单元测试及回归测试，必要时运行指定 UI 测试。
6. 播放引擎大规模重构、数据库迁移、底层架构调整、可能影响整个应用的工程配置：MAY 建议全量 CI，但 MUST 说明原因并等待用户针对该次任务明确同意。
7. 修改测试框架、CI 工具和选测机制：MUST 优先通过 Python 工具测试、模拟输入和静态检查验证，MUST NOT 仅因修改 CI 工具本身就强制运行全量 CI。
8. 未知或无法判断影响范围的改动：MUST 说明风险并提供建议，MUST NOT 直接自动升级为全量 CI。

`tools/select_tests.py` 的 `recommend_full` 只是建议，MUST NOT 自动作为全量 CI 执行；只有用户针对该次任务明确授权时才可使用 `--full`。

## Dev 转正式版

- 已经通过测试或真机验收的 Dev 功能，原样合入正式版时 MUST 复用已有验证结果。
- MUST NOT 仅因切换分支、合并提交、提升版本号、修改 CHANGELOG、修改 Bundle ID 或切换正式版图标而重复执行全量测试。
- 转正式版前 MUST 检查实际代码差异，确认没有引入意外业务逻辑变化。
- 如果合并冲突导致业务代码变化，MUST 仅针对变化部分进行必要验证。
- 如果正式版与 Dev 版存在实际功能差异，MUST 针对差异验证。
- MUST NOT 将用户真机验收虚报为自动化测试通过；两者 MUST 分别如实记录。
- 用户确认 Dev 转正后，MAY 直接完成合并和正式 IPA 提交，MUST NOT 要求重新走一遍完整 Dev 测试流程。

## 沟通与授权

- 说明用户能看到的变化 MUST 用白话中文。代码存在、CI 通过、可以安装、手机验收是四件不同的事，MUST 分开说明，MUST NOT 互相代替。
- 新功能或改变已有行为、交互：MUST 先说明以前/以后看到什么和做法，取得用户确认。修 bug：MUST 先报告原因和打算的修法。已确认的范围 MAY 直接推进。
- 只做功能和实际问题修复；MUST NOT 做无明确需要的改名、格式整理或重构。
- 调整已有动画时先确认用户认可的版本和要改的参数。只调封面曲线时保留原生缩放、图层交接和手势，沿用已验收的轨迹，检查迷你栏普通位置和贴底位置。不要重做转场或加拦截触摸的蒙层。

## 改动与测试

- 一件事 MUST 一个分支、一个 PR，MUST 只经 PR 合并进 develop；MUST NOT 直接推 develop。合并前 MUST 按「测试范围」完成与改动相称的验证；全量 CI 仅在用户针对当次任务明确授权后运行。
- 本机 MUST NOT 编译 App、跑 Swift 测试或模拟器；本机只跑 `uv run tools/ship.py check` 和 Python 工具测试。指定测试 SHOULD 用 `ship.py test --only Target/Class[/method]`。`ship.py test`、`ci.py test` 和 CI 工作流未指定范围时 MUST NOT 自动执行全量测试，只做工具检查或明确提示。
- 每个 bug 修复 MUST 配一个修复前会失败的回归测试，SHOULD 放在能覆盖它的最低一层：能在单元测试验证的 SHOULD NOT 放界面测试。
- 测试失败 MUST 修业务或测试的真实原因：MUST NOT 删测试、放宽断言、改时限，或靠反复重跑凑绿。测试尚未开始的环境故障 MAY 重跑；执行机失联、网络异常、额度不足等 MUST 按环境故障记录。未跑、失败和中断 MUST 如实记录，MUST NOT 写成通过。已知失败 MUST 报告给用户，由用户决定是否继续。
- MUST NOT 用固定延时或「先等某个元素出现」的门掩盖时序问题；MUST 先用证据（`.xcresult`、截图、录屏）找到真实机制。
- 同一页切换内容（分段、面板、图表点选、按钮或提示的出现与消失等）时，切换前后高度和位置 MUST 保持不变，避免内容跳动。改到这类界面时 MUST 配一个比较切换前后高度或位置的 UI 测试，并 SHOULD 按常用字号、较大字号与窄屏各看一次。
- 用户可见改动按用户确认的范围使用 `ship.py ipa`，由用户在设备上验收。需要测试时另行手动发起 Auraliva CI。MUST NOT 把提交打包任务当成验收通过，MUST NOT 让 IPA 提交自动触发全量 CI。
- 改动 `tools/select_tests.py` 的对应关系时 MUST 同步更新 `tools/test_select_tests.py`；新增被选测依赖的源码文件 MUST 补映射。未映射的 App 源码走整个单元测试目标，不因此拉起整套 UI 测试，使用选测时 MUST 记录实际范围和未映射文件。改动路径对应的验证方式 MUST 按上面的「测试范围」执行；`select_tests.py` 的 `recommend_full` 只是建议，MUST NOT 自动作为全量 CI 执行。

## 更新记录（CHANGELOG）

- 助手 MUST 随每项改动维护 `CHANGELOG.md`。功能或修复 MUST 在当前版本小节按「新增 / 修复 / 改进」写用户可见变化，保留累计条目；措辞 MUST 按事实，MUST NOT 把代码合入、CI 通过或可安装写成手机验收通过。
- IPA 构建任务摘要取自当前版本小节，保留模拟器测试是否运行的说明和[对应源码入口](docs/source.md)。构建只上传 Actions 任务产物。公开仓库的日志和可下载产物应避免包含个人资料、凭据或私有素材。
- 开始新版本 MUST 只用 `uv run tools/ship.py version patch|minor|major|X.Y.Z` 提高版本号，新版本 MUST 严格高于当前版本；命令只改工作区，由使用者提交。CHANGELOG 顶部 MUST 以「## X.Y.Z（开发中）」起新小节，经 PR 合入。
- 开发期间持续累积当前小节。用户真机验收并确认转正后，MUST 把标题改为「## X.Y.Z（YYYY-MM-DD 发布）」（北京时间的发布日期），单独开一个 PR；下一版本重新起开发中小节。

## 仓库维护

- MUST NOT 删除 Release、标签、其他开发分支、历史 PR 或构建产物。MUST NOT 删除 develop 或上游 main，MUST NOT 强推或重写 develop 历史。PR 合并后 MUST 删除它自己的分支。

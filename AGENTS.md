# Auraliva 自动化开发约定

## Auraliva 项目约定

- 本机为 Windows。Auraliva 的 IPA 只允许在项目自己的 GitHub Actions macOS 执行机上编译和打包。本机仅做代码编辑、Git 操作、静态检查和 Python 工具测试，不尝试本地 iOS 构建。
- 应用名称为 Auraliva。自 0.5.0 起最低支持 iOS / iPadOS 27.0，使用 Xcode 27。保留英文并提供简体中文，计划提供「跟随系统 / 简体中文 / English」选择。中文用词以 iPad 上 Apple Music 的简体中文界面为准。遇到无法核实的译名，写明页面、打开路径和待核对的操作，请用户在实机查看。
- 自用正式版和日常开发版共用 `com.spy.auraliva` 和 `docs/assets/Auraliva.png`。仅高风险测试版使用 `com.spy.auraliva.dev` 和右下带大号斜体 dev 的 `docs/assets/Auraliva-Dev.png`。保留用户原图，不重新绘制。工程使用 1024 × 1024 的 `AppIcon` 与 `AppIconDev`。
- 两种真机 IPA 默认均用 Release。排障先分析现有证据，再用优化构建做 Profile 性能分析，仅当两者都无法定位时才考虑 Debug。IPA 文件名包含用途、版本号和构建号。
- 冷启动直接进入可用内容，不增加品牌开屏、倒计时或人为等待。系统启动画面应与首屏自然衔接。
- GitHub Actions 只产出未签名 IPA，用户使用 Sideloadly 自行签名安装。无需云端签名证书、Apple ID 或 AltStore 安装源。上游的开发版、预览、安装源和发布规则仅供参考。
- 项目仓库为 `ngbyspy/Auraliva`，开发分支为 `develop`。`tools/ship.py` 只向该仓库发起任务。保留 `upstream` 以拉取原版，切勿向上游推送代码或发起任务。测试与打包仅手动触发。
- 提交 IPA 构建后只报告提交情况，不监控、不轮询、不抓日志、不下载产物，等待用户反馈。

## Auraliva 开发与测试

适用于整个仓库。测试与发布流程见 [云端测试与构建](docs/ci-and-release.md)，界面规范见 [docs/ios-ui-spec.md](docs/ios-ui-spec.md)。

本仓库约定文档中的 MUST、MUST NOT、SHOULD、SHOULD NOT、MAY 按 RFC 2119 与 RFC 8174 解释，且仅在以全大写出现时具有该含义。

## 沟通与授权

- 说明用户能看到的变化 MUST 用白话中文。代码存在、CI 通过、可以安装、手机验收是四件不同的事，MUST 分开说明，MUST NOT 互相代替。
- 新功能或改变已有行为、交互：MUST 先说明以前/以后看到什么和做法，取得用户确认。修 bug：MUST 先报告原因和打算的修法。已确认的范围 MAY 直接推进。
- 只做功能和实际问题修复；MUST NOT 做无明确需要的改名、格式整理或重构。
- 调整已有动画时先确认用户认可的版本和要改的参数。只调封面曲线时保留原生缩放、图层交接和手势，沿用已验收的轨迹，检查迷你栏普通位置和贴底位置。不要重做转场或加拦截触摸的蒙层。

## 改动与测试

- 一件事 MUST 一个分支、一个 PR，MUST 只经 PR 合并进 main；MUST NOT 直接推 main。合并前 MUST 手动运行并通过相关 Auraliva CI 测试。
- 本机 MUST NOT 编译 App、跑 Swift 测试或模拟器；本机只跑 `uv run tools/ship.py check` 和 Python 工具测试。指定测试 SHOULD 用 `ship.py test --only Target/Class[/method]`。
- 每个 bug 修复 MUST 配一个修复前会失败的回归测试，SHOULD 放在能覆盖它的最低一层：能在单元测试验证的 SHOULD NOT 放界面测试。
- 测试失败 MUST 修业务或测试的真实原因：MUST NOT 删测试、放宽断言、改时限，或靠反复重跑凑绿。测试尚未开始的环境故障 MAY 重跑。未跑、失败和中断 MUST 如实记录，MUST NOT 写成通过。已知失败 MUST 报告给用户，由用户决定是否继续。
- MUST NOT 用固定延时或「先等某个元素出现」的门掩盖时序问题；MUST 先用证据（`.xcresult`、截图、录屏）找到真实机制。
- 同一页切换内容（分段、面板、图表点选、按钮或提示的出现与消失等）时，切换前后高度和位置 MUST 保持不变，避免内容跳动。改到这类界面时 MUST 配一个比较切换前后高度或位置的 UI 测试，并 SHOULD 按常用字号、较大字号与窄屏各看一次。
- 用户可见改动按用户确认的范围使用 `ship.py ipa`，由用户在设备上验收。需要测试时另行手动发起 Auraliva CI。MUST NOT 把提交打包任务当成验收通过。
- 改动 `tools/select_tests.py` 的对应关系时 MUST 同步更新 `tools/test_select_tests.py`；新增被选测依赖的源码文件 MUST 补映射。未映射的 App 源码走整个单元测试目标，不因此拉起整套 UI 测试，使用选测时 MUST 记录实际范围和未映射文件。只有文档的改动只跑静态检查与工具测试；工具、工作流、测试和工程配置改动仍走全量。

## 更新记录（CHANGELOG）

- 助手 MUST 随每项改动维护 `CHANGELOG.md`。功能或修复 MUST 在当前版本小节按「新增 / 修复 / 改进」写用户可见变化，保留累计条目；措辞 MUST 按事实，MUST NOT 把代码合入、CI 通过或可安装写成手机验收通过。
- IPA 构建任务摘要取自当前版本小节，保留模拟器测试是否运行的说明和[对应源码入口](docs/source.md)。构建只上传 Actions 任务产物。公开仓库的日志和可下载产物应避免包含个人资料、凭据或私有素材。
- 开始新版本 MUST 只用 `uv run tools/ship.py version patch|minor|major|X.Y.Z` 提高版本号，新版本 MUST 严格高于当前版本；命令只改工作区，由使用者提交。CHANGELOG 顶部 MUST 以「## X.Y.Z（开发中）」起新小节，经 PR 合入。
- 开发期间持续累积当前小节。用户真机验收并确认转正后，MUST 把标题改为「## X.Y.Z（YYYY-MM-DD 发布）」（北京时间的发布日期），单独开一个 PR；下一版本重新起开发中小节。

## 仓库维护

- MUST NOT 删除 Release 和标签，MUST NOT 删除 main，MUST NOT 强推或重写 main 历史。PR 合并后 MUST 删除它的分支。

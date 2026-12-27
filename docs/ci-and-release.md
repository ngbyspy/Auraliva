# Auraliva 云端测试与构建

Auraliva 使用私有仓库 [ngbyspy/Auraliva](https://github.com/ngbyspy/Auraliva) 的 `develop` 分支。Windows 只做编辑、Git 操作和工具检查。IPA 由 GitHub 托管的 `xcode-27` 执行机生成。推送、PR 和定时器均不会启动任务。

## 打包与安装

1. 打开 [Auraliva IPA](https://github.com/ngbyspy/Auraliva/actions/workflows/ipa.yml)，选择 **Run workflow** 和已推送的分支。
2. 默认使用 `standard`。只有需要隔离高风险改动时才选 `dev`。每次任务只生成一个版本。
3. 任务成功后，在该次运行页的 **Artifacts** 下载对应压缩包，解压得到 IPA 和 `SHA256SUMS.txt`。产物配置为保留 14 天。
4. 用 Windows 上的 Sideloadly 给 IPA 签名，再安装到 iPad。日常升级应沿用相同的签名身份及签名后标识。两版并装时应保留不同的标识。首次安装不会自动继承原项目的沙盒。

| 渠道 | 未签名 Bundle ID | 图标资源 | 文件名示例 |
| --- | --- | --- | --- |
| 正式和日常 | `com.spy.auraliva` | `AppIcon` | `Auraliva-0.5.0-build1.ipa` |
| 高风险测试 | `com.spy.auraliva.dev` | `AppIconDev` | `Auraliva-Dev-0.5.0-build2.ipa` |

两版使用同一个 `Auraliva` 工程和 Scheme，应用名称相同。版本号来自 [project.yml](../project.yml) 的 `MARKETING_VERSION`。构建号取 GitHub 工作流的运行序号，同一次任务的第二次尝试会追加 `.2`，便于区分下载文件。

[IPA 工作流](../.github/workflows/ipa.yml) 先运行静态检查和工具测试，再通过 XcodeGen 生成工程，使用 Xcode 27 编译 Release 真机目标，禁用签名。打包脚本检查名称、标识、图标、版本、设备族、后台音频、arm64 和压缩包结构，将 [MIT 授权](../LICENSE) 随包保存。工作流只有仓库内容读取权限，不创建 Release、标签或安装源，不回写分支。GitHub 无需签名证书和 Apple ID。

## 命令行入口

通过 GitHub CLI 登录有仓库权限的账号后，可用 [ship.py](../tools/ship.py) 提交任务。工具会核对工作区和远端分支。IPA 提交后即结束，不轮询或自动下载。

| 目的 | 命令 |
| --- | --- |
| 本机检查和 Python 工具测试 | `uv run --locked tools/ship.py check` |
| 正式和日常 IPA | `uv run --locked tools/ship.py ipa` |
| 高风险测试 IPA | `uv run --locked tools/ship.py ipa --channel dev` |
| 单元及界面测试 | `uv run --locked tools/ship.py test --full` |
| 指定测试类 | `uv run --locked tools/ship.py test --only AuralivaTests/PlaybackQueueTests` |

## 测试和验收

[Minidisc 体验包](../.github/workflows/minidisc.yml)仅手动运行，固定检出公开仓库的 b5bc777 版本，沿用自己的 iPhone 设备族和 iOS 26.1 部署目标。该工作流不读取私有仓库源码。重签安装后，CarPlay 和 Siri 可能因缺少授权而不可用。

[Auraliva CI](https://github.com/ngbyspy/Auraliva/actions/workflows/ci.yml) 单独手动运行 iOS 27 iPhone 模拟器测试。指定测试时取消 `full`，将目标、类或方法填到 `only`，多个选择器用空格分隔。未指定范围时默认全量。测试结果、日志及截图作为测试任务的产物保存。可用 [select_tests.py](../tools/select_tests.py) 根据变更路径获取选测建议。

Auraliva 从 0.5.0 开始要求 iOS / iPadOS 27.0，保留 iPhone、iPad 两种设备族。打包任务不运行 XCTest。iPadOS 27 真机布局、图标裁切和实际播放需要独立验收，见[真机检查](device-verification.md)和[适配计划](auraliva-phase-one.md)。

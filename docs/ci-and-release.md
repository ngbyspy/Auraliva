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
| 单元及界面测试 | `uv run --locked tools/ship.py test --full` |
| 指定测试类 | `uv run --locked tools/ship.py test --only AuralivaTests/PlaybackQueueTests` |

## 测试和验收

[Minidisc 体验包](../.github/workflows/minidisc.yml)仅手动运行，固定检出公开仓库的 b5bc777 版本，沿用自己的 iPhone 设备族和 iOS 26.1 部署目标。该工作流独立检出 Minidisc，见[源码及声明](source.md#minidisc)。重签安装后，CarPlay 和 Siri 可能因缺少授权而不可用。

[Auraliva CI](https://github.com/ngbyspy/Auraliva/actions/workflows/ci.yml) 单独手动运行 iOS 27 iPhone 模拟器测试。指定测试时取消 `full`，将目标、类或方法填到 `only`，多个选择器用空格分隔。未指定范围时默认全量。测试结果、日志及截图作为测试任务的产物保存。可用 [select_tests.py](../tools/select_tests.py) 根据变更路径获取选测建议。

Auraliva 从 0.5.0 开始要求 iOS / iPadOS 27.0，保留 iPhone、iPad 两种设备族。打包任务不运行 XCTest。iPadOS 27 真机布局、图标裁切和实际播放需要独立验收，见[真机检查](device-verification.md)和[适配计划](auraliva-phase-one.md)。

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

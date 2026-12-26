# Auraliva 原版构建基线

2026-12-27 · [技术摸底与下一步计划](auraliva-phase-one.md)

**本次构建在工具链准备阶段停止。** Windows 主机上没有 Xcode，Swift 编译没有开始。原版的 Python 工具检查通过。另查到同一提交在上游的 iPhone 模拟器上曾完成编译和测试。iPadOS 27、设备安装和真机播放均未验收。

## 复查对象

在独立的 `LosslessPlayer/` 原版工作区检查 [1311b68054bb8cbc7401b87cabce7fb8113bcb39](https://github.com/iskerwin/LosslessPlayer/commit/1311b68054bb8cbc7401b87cabce7fb8113bcb39)，与 Auraliva 初始化时的 Git 文件树相同，树对象为 `75a9640cd351abcc59a2cc93b304aa8760a2d4b7`。原始版权为 `Copyright (c) 2026 Kerwin`，见 [LICENSE](../LICENSE)。

| 项目 | 实际情况 |
| --- | --- |
| 本机 | Windows x64，系统版本 10.0.26100，Git 2.52.0.windows.1，uv 0.11.2 |
| 工程 | [project.yml](../project.yml) 由 XcodeGen 生成工程与 App/Info.plist，二者均被 Git 忽略。版本 0.4.0，构建号默认 1，Swift 5 语言模式，最低 iOS 17.0，未指定开发团队 |
| 构建工具 | PATH 中找不到 xcodebuild、xcrun、xcodegen、swift、swiftc，也没有可用的 Apple SDK 或模拟器 |
| Python | 默认 uv 离线查找未找到指定的 3.12，首次检查退出码 2。先用本机 3.13.12 复查，再显式指定本机 Codex 自带的 3.12.16，按原锁文件复测。没有下载或升级解释器 |
| 结果 | 两个版本均通过 45 项 Python 工具测试、`git diff --check HEAD` 和工作流制表符检查。3.12.16 的检查退出码为 0 |

## 实际执行范围

1. 核实 Git 提交、工作区、生成物和工具链。对原版运行 [ship.py check](../tools/ship.py)，指定本地 3.12.16 后的命令为 `uv run --locked tools/ship.py check`。设置 `UV_OFFLINE=1`、`UV_PYTHON_DOWNLOADS=never` 和 `PYTHONUTF8=1`。虚拟环境放在开发仓库已忽略的 `.venv/`。
2. 以 Python 工具检查方式单独调用 [ci.py](../tools/ci.py) 的 `prepare(simulator=False)`。用 `unittest.mock.patch` 拦住其启动外部命令的 `run`，保留实际 Xcode 探测。脚本查找 `/Applications/Xcode_26*.app` 时即报「执行机上没有 Xcode 26」，检查进程退出码 1，尚未触及拦截点。
3. 未执行 XcodeGen、xcodebuild、Swift 测试、模拟器或打包。没有新建远端、推送、触发云端任务或生成 IPA。上游 [开发约定](../AGENTS.md) 也将本地工作限定在静态检查和 Python 工具测试，编译交给 macOS 执行机。

## 上游已有的验证证据

只读核对相同 SHA 的三次定时全量检查。三份日志均显示 Xcode 26.6（17F113）、iPhoneSimulator 26.5 SDK、iPhone 16e 模拟器和 iOS 26.2 运行时。日期采用任务开始时间的 UTC 日期。

| 日期 | 上游任务 | 单元测试 | UI 测试 |
| --- | --- | --- | --- |
| 2026-12-06 | [#310](https://github.com/iskerwin/LosslessPlayer/actions/runs/47704737899) | 242 通过 | xcodebuild 超过 20 分钟，任务失败 |
| 2026-12-14 | [#311](https://github.com/iskerwin/LosslessPlayer/actions/runs/49214364830) | 242 通过 | 25 通过，任务成功 |
| 2026-12-20 | [#312](https://github.com/iskerwin/LosslessPlayer/actions/runs/50660622463) | 242 通过 | xcodebuild 超过 20 分钟，任务失败 |

两次失败显示的是整段 UI 命令超时。日志最后启动的用例不同，不能据此把故障归到某个控件。复现时分别记录构建、启动、每个用例和截图的耗时，保留失败的 xcresult 和日志，避免仅放宽时限或重跑到通过。以上记录没有覆盖 iPad 或 iOS 27。

同一批日志还有两类值得保留的警告。[ArtworkCache.load](../App/ArtworkCache.swift) 在异步上下文直接调用 `lock/unlock`，编译器提示 Swift 6 语言模式会报错。[音量视图](../App/NowPlayingView.swift) 使用已标记弃用的 `showsRouteButton`。先用现有 Swift 5 语言模式验证新 SDK，语言模式迁移另行评估。

## GitHub Actions 云端基线构建步骤

本机为 Windows。Auraliva 的 IPA 仅通过项目自己的 GitHub Actions macOS 执行机编译和打包。以下为品牌更名后的设备编译示例，供云端执行机使用。前文的原版基线结果保持不变。

先用原提交、Xcode 26 工具链和 iPhone 模拟器复现历史结果，再保持提交和部署目标不变，用 Xcode 27 与 iPadOS 27 模拟器验证。用 `xcrun simctl list devices available` 确认实际可用的设备和运行时。

```sh
git rev-parse HEAD
xcodebuild -version
xcodebuild -showsdks
xcodegen --version
xcodegen generate
xcodebuild -project Auraliva.xcodeproj -scheme Auraliva \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build/device CODE_SIGNING_ALLOWED=NO build
```

这一步仅验证未签名设备目标能否编译。随后在隔离的模拟器分别执行单元与 UI 套件，检查产物的 Info.plist、架构、设备族、方向、场景清单、图标和后台音频。真机运行还需在签名后核对实际 Bundle ID 和容器。

**数据隔离**　[截图模式](../App/ScreenshotFixture.swift) 会向当前 App 的 `Documents/Music` 写测试音频、封面、`library.json` 和 `playback.json`。[UI 测试](../UITests/GlassScreenshots.swift) 会传入 `-screenshotMode`。真机性能测试应使用空白测试容器，避免覆盖日常资料库。

**Auraliva 首包**　[工具入口](../tools/ship.py)指向私有仓库 `ngbyspy/Auraliva`。[打包脚本](../tools/ci.py)沿用 Xcode 26、SDK 26 和最低 iOS 17。首包仅编译真机 Release 并检查未签名包。模拟器测试是独立任务，现有测试脚本选择 iOS 26 的 iPhone。iPadOS 27 实测和新工具链验证见[后续计划](auraliva-phase-one.md)。

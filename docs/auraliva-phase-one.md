# Auraliva 第一阶段技术摸底

2026-12-27 · /ɔː.rəˈliː.və/ · [原版构建基线](auraliva-baseline.md)

**Auraliva 将保留 LosslessPlayer 的资料库和播放架构，逐步接入 FrontAM 的界面效果。** 首包已在 iPad 上试用。即使窗口缩小到手机宽度，播放器的手势和转场仍有改进空间。以下保留第一阶段的源码及上游 CI 调研，后续工作见[架构方向与接入计划](#架构方向与接入计划)。

## 工作区与来源

```text
AuralivaAbout/
├── Auraliva/                  日常开发仓库
│   ├── App/                   30 个 Swift 文件、资源与本地化
│   ├── Tests/                 8 个单元测试源文件
│   ├── UITests/               2 个 UI 测试源文件
│   ├── project.yml            XcodeGen 工程定义
│   ├── tools/                 工具检查、选测和打包脚本
│   ├── .github/workflows/     手动测试和未签名 IPA 构建
│   ├── docs/                  上游技术资料与本次记录
│   └── LICENSE                原始 MIT 授权
├── LosslessPlayer/            独立保留的原版，用于复现与对照
├── Minidisc/                  独立保留的设计参考
├── NeoMusic/                  播放器与 iPad 界面参考
└── FrontAM/                   NeoMusic 锁定的界面包源码
```

外层仅作容器，子目录分别管理独立的 Git 历史。开发仓库与原版均直接以 [iskerwin/LosslessPlayer 的 1311b68](https://github.com/iskerwin/LosslessPlayer/commit/1311b68054bb8cbc7401b87cabce7fb8113bcb39) 为起点，保留原提交历史和 [MIT 授权](../LICENSE)。各仓库保留自己的 `upstream` 拉取地址，本机将对应推送地址设为 `DISABLED` 防误推。Auraliva 的初始化文档在 `docs/phase-one`，本地 `main` 留在原版。个人 `origin` 指向项目仓库 [ngbyspy/Auraliva](https://github.com/ngbyspy/Auraliva)，开发分支为 `develop`。首次上传时禁用了 GitHub Actions。Auraliva 的[构建和测试](ci-and-release.md)仅允许手动触发。

[Loriage/Minidisc 的 b5bc777](https://github.com/Loriage/Minidisc/commit/b5bc7773a9e8703db2d1e9fde97ff49f6649bdc5) 使用 MPL 2.0，源自 Cassette，详见其 LICENSE、COPYRIGHT 和 NOTICE。本次未移入代码、图标、图片或包依赖。

## 从导入到播放

| 环节 | 现有实现 | 开发时保留的行为 |
| --- | --- | --- |
| 应用与窗口 | [AuralivaApp](../App/AuralivaApp.swift) 持有两个 `@StateObject`，通过 `WindowGroup` 注入根视图。两个 Store 都在主 Actor 上运行 | 曲库变化时核对队列。场景离开活跃态时保存播放位置。未来所有窗口共用一次播放会话 |
| 导入与扫描 | [AudioScanner](../App/AudioScanner.swift) 是独立 actor。支持复制文件和授权文件夹两种来源，后者通过安全作用域书签和相对路径访问。扫描 FLAC、M4A、WAV、AIFF、CAF、MP3、AAC 等文件 | 文件后缀不保证可解码或无损。外部文件夹保留授权、失效提示和重新扫描，移除条目时区分副本与原文件 |
| 资料库 | [LibraryStore](../App/LibraryStore.swift) 维护 `LibrarySnapshot`、曲目索引、专辑与艺人分组、歌单、收藏和搜索缓存。[数据模型](../App/Track.swift) 包含队列与播放状态 | `Documents/Music` 下分开保存 `library.json`、`library.backup.json` 和 `playback.json`，进度更新不重写整库 |
| 播放控制 | [PlayerStore](../App/PlayerStore.swift) 负责当前曲目、队列顺序、随机与循环、预载、打断、路由和锁屏控制。独立的 `PlaybackClock` 每 0.5 秒读取引擎时间，播放中约每 5 秒异步保存进度 | 不让整个资料库跟着进度重绘。拖动预览与真实播放时间隔离。播放中断仅在此前正在播放且系统允许时自动恢复 |
| 音频 | [EnginePlayer](../App/EnginePlayer.swift) 用 `AVAudioFile` 读取本地文件，在 `AVAudioEngine` 内由 `AVAudioPlayerNode.scheduleSegment` 送入主混音器，再交给系统输出 | 稳态增益 1，不插入均衡或效果器。[音频路径评估](../App/AudioPath.swift) 依据音源、实际会话采样率和输出路由判断，不承诺所有设备逐位无损 |
| 曲目边界 | [GaplessPlayback](../App/GaplessPlayback.swift) 比较解码格式、采样率与声道数。满足条件时提前排入下一首，失效令牌阻止旧回调推进队列。预载失败则走普通换曲流程 | 保留 seek、队列编辑、切换路由和中断后的失效处理。[TransportFader](../App/TransportFader.swift) 与 [串行驱动](../App/TransportEnvelopeDriver.swift) 处理切换时的短淡出、静音和淡入。界面动画不能控制音频调度 |

### 离线边界

本地曲目的播放链路不需要服务器。**0.4.0 预设开启。自 0.5.0 起「设置 → 自动补全专辑与封面」默认关闭，已有明确选择则沿用。** 用户开启后，应用在启动、导入或扫描时可能为缺失的信息发起 [MusicBrainzClient](../App/MusicBrainzClient.swift) 查询。按请求类型可能发送标题、艺术家、专辑、时长或发行标识，封面来源还包括 Cover Art Archive、Apple 和网易云音乐。[设置页](../App/SettingsView.swift) 提供开关，手动识别、批量补全与手动换封面还有各自入口。iCloud 或第三方文件提供器也可能按需下载。

保留用户主动补全的能力，并说明发给哪些服务。验收时分别测试飞行模式下的本地文件、在线但未授权查询、用户主动查询、云端文件尚未下载四种情况。检查实际请求，不用截图模式替代新装测试，因为它会跳过自动查询。尚未接入在线播放。

## 导航、玻璃与动画

- [LibraryView](../App/LibraryView.swift) 管理导入、弹窗和播放器展示。资料库、歌单、收藏、搜索四个标签各自维护 `NavigationPath`，由 `@Observable LibraryNavigation` 协调。搜索是普通第四个标签。重复点搜索聚焦，重复点歌单回到根页，由 [UIKit 代理](../App/SearchTabReselect.swift) 辅助实现。
- iOS 26.1 起用 `tabViewBottomAccessory(isEnabled:)` 控制迷你条，26.0 在附件内条件显示内容，旧系统走 `safeAreaInset`。[PlayerCard](../App/PlayerCard.swift) 按系统附件位置调整紧凑内容，原生附件保留系统底板。[MusicChrome](../App/MusicChrome.swift) 使用玻璃按钮与柔和滚动边缘。播放背景取封面色，约 0.4 秒渐变。
- [详情页](../App/DetailZoom.swift) 在 iOS 18+ 使用 SwiftUI 匹配源和系统缩放。迷你条打开播放页走另一条路径，由 [PlayerPresentation](../App/PlayerPresentation.swift) 托管 SwiftUI，iOS 18+ 用 [UIKit 卡片转场](../App/PlayerCardTransition.swift)。开合用迷你条快照和 0.45 秒弹簧动画。下拉时全宽跟手移动，超过高度四分之一或快速下甩可收起，快速上甩保留。锚点无效或开启减少动态效果时开合改用淡化。iOS 17 为普通全屏展示。
- [NowPlayingView](../App/NowPlayingView.swift) 区分横滑切歌与纵向收起。歌词和封面切换，队列按钮控制封面缩为小图。系统音量用 `MPVolumeView`，输出选择用 `AVRoutePickerView`。切换面板时应验证歌词滚动、队列拖排和进度拖动互不抢手势。
- [ArtworkCache](../App/ArtworkCache.swift) 用 ImageIO 在后台降采样、合并重复请求，显示档位为 240、540、700 像素，缓存成本上限设为 48 MiB。大屏应对照封面实际显示像素检查清晰度，同时测缓存占用和首次展开卡顿，再决定是否增加大图档位。

## iPadOS 27 适配判断

[工程定义](../project.yml) 包含设备族 1、2 和四个方向。资料库和歌单已使用自适应网格。0.4.0 基线最低支持 iOS 17。0.5.0 起最低支持 iOS / iPadOS 27.0，云端统一使用 Xcode 27。

| 优先级 | 代码现状与风险 | 首要验证 |
| --- | --- | --- |
| 高 | 主线无专用侧栏或多栏详情。上游 [feat/ipad-sidebar](https://github.com/iskerwin/LosslessPlayer/tree/1534fcb1ec32b13ec5a8b560dac031ea0f6ac6ec) 按设备类型启用 `.sidebarAdaptable`，把艺术家、专辑、歌曲、最近播放放进仅侧栏显示的「浏览」分组 | 先读该分支的 [4 项 iPad 用例](https://github.com/iskerwin/LosslessPlayer/blob/1534fcb1ec32b13ec5a8b560dac031ea0f6ac6ec/UITests/IPadSidebarTests.swift)。选中侧栏专辑并进入详情，收窄到标签栏时把选择映射回可见的资料库入口，保留详情、返回路径和滚动位置。再展开检查恢复 |
| 高 | [Apple 的 27 发布说明](https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-27-release-notes) 第 164516837 项说明，使用 27 SDK 构建后，`TabView` 选择隐藏或不可用的标签可能崩溃 | 条件隐藏标签和窗口恢复时都保证选择有效。此项是引入侧栏方案时的风险，主线四个标签未发现同类隐藏逻辑 |
| 高 | [系统附件](https://developer.apple.com/documentation/swiftui/view/tabviewbottomaccessory(isenabled:content:)) 支持 iPadOS 26.1+ 的动态开关，文档对折叠内联的示例明确限定 iPhone。[原生侧栏样式](https://developer.apple.com/documentation/swiftui/tabviewstyle/sidebaradaptable) 在 iPadOS 可让顶部标签栏转为侧栏 | 比较横竖屏、宽窄窗和侧栏切换下附件的实测位置。滚动、旋转、切歌、进出后台后验证仍能一按展开，转场源落在本窗口可见区域。保留 [迷你条稳定性回归测试](../Tests/MiniAccessoryStabilityTests.swift) |
| 高 | App 已使用 SwiftUI 场景生命周期。工程未显式列出多窗口支持键，无法仅凭 `WindowGroup` 判定成品能同时打开两个窗口。重选标签的代理还会遍历其他场景的关键窗口 | 核对生成产物的 [UIApplicationSupportsMultipleScenes](https://developer.apple.com/documentation/bundleresources/information-property-list/uiapplicationscenemanifest/uiapplicationsupportsmultiplescenes)。若启用，逐窗保存导航、搜索和弹窗。双窗并排时操作 A 不应让 B 获得焦点，共用播放、队列和遥控注册 |
| 中 | 播放内容最大宽 560 pt，高度低于 600 pt 或辅助功能字号下改为滚动。大屏仍是单列。卡片按容器边界和附件位置计算转场 | 对照同机 Apple Music 确定宽窗的封面、控制区与歌词或队列位置。先验证缩放途中、拖动取消和恢复，窄窗与大字号下所有控制可达 |
| 中 | 27 发布说明第 170005251 项涉及 UIKit 弹出控制器的特征继承路径。当前用自定义转场和深色宿主 | 在浅色资料库展开深色播放页，切换系统外观、增大对比度、降低透明度并调整窗口大小，检查首末帧、文字、玻璃、原生音量和 AirPlay 控件 |

上游侧栏分支未包含主线后来的卡片转场与中断续播修复。应从当前主线做小范围实验，保留现有的播放路径。尤其要防止每次宽度变化都重建整个 `LibraryTabs`，上游为避免迷你条重建时丢失点按，已隔离导航状态、命令引用和播放进度。

## Minidisc 的可取之处

该项目的 [Xcode 配置](https://github.com/Loriage/Minidisc/blob/b5bc7773a9e8703db2d1e9fde97ff49f6649bdc5/Minidisc.xcodeproj/project.pbxproj) 只面向 iPhone，最低 iOS 26.1。本地可从 `Minidisc/assets/screenshots/` 查看 `home.jpeg`、`album.jpeg`、`player.jpeg`。下表的文件路径相对于 `Minidisc/Minidisc/`，动作来自源码分析。

| 参考点 | 设计思路 | 在 Auraliva 中如何验证 |
| --- | --- | --- |
| `Views/Main/PlayerContainer.swift` | 展示对象单独持有附件位置、封面快照、挂载、展开和拖动状态。缩回完成后无额外动画地重新连接迷你条 | 保留现有 UIKit 转场，逐帧看封面是否闪白、重影、二次弹跳。旋转后重新确认锚点 |
| `Views/Main/FullPlayerView.swift` | 封面与队列标题通过匹配几何保持视觉连续，歌词上下边缘渐隐，播放控制留在内容切换区域外 | 比较打开队列和歌词前后的按钮位置、可点区域及焦点。宽窗布局以 iPad 上的 Apple Music 为准 |
| `DesignSystem/Theming/PlayerBackgroundPalette.swift` | 用封面采样色做纵向渐变，为每个颜色限制亮度，维持白色控制的可读性 | 对比 Auraliva 现有纯色方案，先用白色、黑色、高饱和与无封面样本检查文字对比度和切歌成本 |
| `Views/Main/PlayerArtworkView.swift` | 动态封面受场景活跃状态、低电量模式、减少动态效果和用户偏好控制 | 若未来引入动态封面，只让可见区域活动。先测静图基线，不预引入网络服务或视频依赖 |
| `ObservableState/PlayerState.swift` | 区分播放意图和等待状态，用队列代次与版本抵御迟到的异步结果及失效的行操作 | 本地播放已有队列令牌。未来若接入在线链接，再评估独立等待状态和队列版本的价值 |

## NeoMusic 与 FrontAM 对照入口

[NeoMusic v0.3.4](https://github.com/Fab1e2000/NeoMusic/tree/v0.3.4) 的独立工程锁定 [FrontAM 0.4.10](https://github.com/Fab1e2000/FrontAM/tree/967500f61747bb9fd3527be5b793ec68f91830a2)。本地 NeoMusic 采用稀疏检出，仅排除带声音的演示视频及音频测试样本。NeoMusic 用于对照完整应用的体验，当前 Dev 版接入 FrontAM 0.4.10 的[迷你栏和完整播放页](auraliva-frontam-architecture.md#首版实现)。

- **iPad 侧边栏**　从 NeoMusic 的 `NeoMusic/App/LibraryAppTabs.swift` 看条目分组和选择状态，再看 FrontAM 的 `Sources/FrontAMNavigation/FrontAMTabs.swift`。比较同一张歌单在宽窗、窄窗之间是否能保留详情和滚动位置。
- **歌词**　FrontAM 的 `Sources/FrontAMPlayer/Lyrics/TimedLyricsRenderer.swift` 管理高亮、抬升和长音强调。滚动和当前行对齐分别在 `NativeLyricsScrollInteraction.swift`、`NativeLyricsScrollAlignment.swift`。比较拖动、跳转、切歌时歌词跟随能否恢复。
- **封面过渡**　查看 `Sources/FrontAMPopup/FrontAMPopupArtworkTransition.swift`。重点对照展开时小封面与大封面之间的移动，以及收起中途取消的表现。

## 架构方向与接入计划

详细设计见[播放界面架构与 FrontAM 兼容性](auraliva-frontam-architecture.md)和[播放接口对照表](frontam-player-contract.md)。首次验证聚焦手机宽度窗口的迷你播放器转场。

Auraliva 保留一套播放会话和队列。界面切换、窗口缩放和转场取消都应维持当前曲目、播放位置与队列顺序。以下为初步分工。0.5.0 Dev 的实际接入范围见[首版实现](auraliva-frontam-architecture.md#首版实现)。

| 职责 | 由谁负责 | 接入时要验证的行为 |
| --- | --- | --- |
| 本地资料库与音频 | [LibraryStore](../App/LibraryStore.swift)、[PlayerStore](../App/PlayerStore.swift) 和 [EnginePlayer](../App/EnginePlayer.swift) | 保留文件授权、离线偏好、无缝切歌、后台播放和中断恢复。播放页关闭后音频继续 |
| 界面与播放状态的衔接 | Auraliva 适配层对接 FrontAM 的 [PlayerPlaybackSource](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Shared/PlayerContracts.swift) 和 [PlayerServices](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Shared/PlayerServices.swift) | 将曲目、队列、播放时钟、封面和歌词提供给界面。暂停、跳转、切歌等操作交回现有播放器执行，每次操作只执行一次 |
| 播放器与浏览界面 | 按功能评估 FrontAM 的播放页、迷你播放器、导航和资料库组件 | 拖动进度、歌词滚动时只刷新相关视图。窗口分别保存导航路径和展开状态，共享播放会话 |
| 交互取舍 | Auraliva 在同一台 iPad 上对照 Apple Music、NeoMusic 和 Minidisc | 优先验证用户认可的交互。Minidisc 仅作局部设计参考，具体取舍结合实测反馈确定 |

### 建议的首次验证

1. 在 Dev 版用同一首本地歌曲对比现有转场和 FrontAM 方案。先在手机宽度的窗口内测试点开、慢拖、反向取消、快速收起和连续开合。检查封面是否跳动、按钮是否漏点、音频是否中断。
2. 用[动画诊断](ci-and-release.md#dev-版动画诊断)记录两种方案。现有开合计时位于 [PlayerCardTransition](../App/PlayerCardTransition.swift)，新转场需接入对应的开始和完成事件，避免把缺失样本误读为耗时降低。分别比较首次打开与缓存预热后的结果。
3. 再验证歌词和宽窗布局。普通 LRC 用行级时间，逐字效果用有逐字时间的数据验证。横竖屏切换和缩放后，检查当前歌词、队列、专辑详情与返回路径能否保留。

### 鸣谢和许可

[README](../README.md#鸣谢) 同时鸣谢 LosslessPlayer 与 FrontAM。保留 LosslessPlayer 的 [MIT 许可](../LICENSE)。按 FrontAM 0.4.10 的[许可说明](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/README.md#licenses)，Core、Navigation 和 Pages 使用 MIT。Player 包含 GPL-3.0 来源的代码，Player 与 Popup 都链接 AGPL-3.0-only 的 MelismaControls，Auraliva 使用同包的 MelismaFormats、MelismaModel 解析逐字歌词，完整包也包含这些依赖。实际接入时按所选版本和依赖核对[第三方声明](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/THIRD_PARTY_NOTICES.md)及[播放器来源](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Resources/PlayerSourceNotices.txt)，保留对应版权和许可文本。

## 已确定的应用名称与安装方式

| 用途 | 应用名称 | 未签名包的 Bundle ID | 安装和数据 |
| --- | --- | --- | --- |
| 自用正式版、日常开发版 | Auraliva | `com.spy.auraliva` | 按同一应用升级，签名兼容时覆盖安装，共用数据。须验证降级与资料库迁移 |
| 高风险功能开发测试版 | Auraliva | `com.spy.auraliva.dev` | 签名后保留独立标识，便于并装。单独授权文件夹，使用可丢弃的资料库副本 |

工程默认使用正式版 ID。高风险测试版在[打包脚本](../tools/ci.py)中同时切换 ID 和图标。GitHub Actions 的 macOS 执行机负责生成未签名 IPA，使用者在 Windows 上用 Sideloadly 签名安装。覆盖升级与两个版本并存取决于重新签名后的实际标识和签名身份。原版应用的资料库不会自动迁移到新容器。两个版本仍可能获准访问同一外部文件夹。

1. 已在 [project.yml](../project.yml) 设置标识和显示名，并同步 [InfoPlist.strings](../App/zh-Hans.lproj/InfoPlist.strings)。目前上游大量界面文案直接写在 Swift 源码中，尚无完整的英文翻译资源。保留英文与简体中文，默认跟随系统，计划提供应用内语言选择。切换后检查菜单、搜索、无障碍标签、错误提示与播放连续性。中文按 iPad 上 Apple Music 的简体中文核对，存疑时提供具体操作路径供用户查看。
2. 使用用户的[正式版和日常版原图](assets/Auraliva.png)及[高风险测试版原图](assets/Auraliva-Dev.png)。两份均为 1254×1254 的 RGB PNG，已带圆角和黑色外边。保留原图，[正式版](../App/Assets.xcassets/AppIcon.appiconset/AppIcon.png)和[测试版](../App/Assets.xcassets/AppIconDev.appiconset/AppIconDev.png)均已导出为不透明的 1024×1024 满版资源。系统裁切效果待真机确认。保留系统启动画面，不添加额外开屏、延时或片头，优先展示本地可用内容。
3. 应用 target、scheme 和模块名统一为 `Auraliva`。已同步更新测试导入、选测规则、产品路径、进程过滤、忽略规则、工作流和打包校验。保留表示音质的 “Lossless” 标签。
4. 两版 IPA 默认用 Release，示例为 `Auraliva-0.4.0-build191.ipa` 和 `Auraliva-Dev-0.4.0-build192.ipa`。排障先分析现有证据，再通过 Profile 分析优化构建，仍无法定位才考虑 Debug。Xcode 的 Profile 是性能分析操作，本项目未定义独立的 Profile 编译配置。Sideloadly 直接使用 IPA，无需维护安装源。
5. [MusicBrainz 请求](../App/MusicBrainzClient.swift) 使用 Auraliva 的名称、版本和真实 GitHub 仓库地址。该地址会随请求发给服务方，访问仓库内容仍需授权。软件保留原 MIT 授权和版权声明。

## 回归与验收

用 Sideloadly 安装后验证两种标识能否并存，检查日常版升级、离线查询策略和书签恢复。界面覆盖窄窗、宽窗、横竖屏、连续缩放、多窗口、动态字体、VoiceOver、减少动态效果与透明度。音频覆盖同格式衔接、不同采样率换曲、拖动、连续中断、拔耳机、USB DAC、蓝牙、AirPlay、后台和锁屏遥控。[转场测试](../UITests/PlayerTransitionPerformanceTests.swift) 的模拟器分支仅重复开合，真实卡顿情况仍需在设备上测量。

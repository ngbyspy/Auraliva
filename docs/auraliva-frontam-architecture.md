# Auraliva 播放界面架构与 FrontAM 兼容性

**建议先在 iPad 的手机宽度窗口里验证迷你播放器展开、跟手收起和反向取消。** 保留 Auraliva 现有的本地播放和四个标签页。用同一套播放状态驱动两种可切换的界面，在 Dev 版验证手感和开销后，再决定哪些组件长期保留。侧边栏和资料库改造单独安排。

## 歌词顶栏与下拉收起

0ce86cb 之后的 Dev 版只调整两个交互。FrontAM 的开启动画、跟手阶段、反向取消、播放与暂停缩放仍走上游路径。收起时保留原生缩放，只为大封面下拉增加纵向位移。封面位置数据与拟合见[逐帧测量](artwork-close.md)。

歌词页原有的封面按钮、标题横滑和艺人菜单各有自己的手势。LNPopup 展开后通常要求其他手势先失败。顶栏左、中区域不能稳定下拉的反馈与这个优先级冲突相符。两段参考视频只显示普通播放页，手指起点和歌词页行为需用新包实测。

[顶栏修改](../Integration/FrontAM/lyrics-header.patch)记录窗口内可见歌词标题行的实际底边。歌词页只在触摸从该行及其上方开始时改变手势优先级。「继续播放」队列的歌曲信息行会随列表移动，因此额外测量上沿，起点必须处于当前可见行内。拖动排序或已提起歌曲时停用这项优先级。水平切歌先判方向，下拉沿用 LNPopup 的识别器及取消逻辑。轻点封面仍回到大封面，轻点歌手仍打开原位置菜单。标题本身沿用上游响应，不另添加点击动作。没有叠加触摸视图。队列正文仍按按下时的滚动位置判断是否可下拉收起，单次滑动回到顶部不会同时关闭。

真机复核时在相同窗口宽度下分别从左侧封面、标题、艺人名、星标和更多按钮向下拖。再验证轻点、标题横滑、歌词滚动、拖动一半取消、快速重新打开、缩窗和恢复大窗。比较两种底栏位置下的落点。

## 首版实现

0.5.0 Dev 的第一次实现（ed1dbf6）把 FrontAM 播放页装进独立的 UIKit 容器。原生迷你栏快照、单独移动的封面和大封面需要在不同时间交接。第二段真机录屏的 4.70 秒可见黑色卡片上只剩小封面，4.77 秒封面与标题错位，6.33 秒左右背景暗下去。对照右侧 NeoMusic 的 10.50 至 10.73 秒，背景在封面缩小期间仍保持颜色。左侧 Apple Music 的 14.37 至 14.73 秒，封面和卡片一起展开。录屏为 30 帧每秒，无法用它断定漏帧数或弹簧参数。

0ce86cb 把[窗口播放器](../App/FrontPlayback.swift)挂在[标签页](../App/LibraryView.swift)上。当时只在 Dev 默认启用，旧版可在「设置」切换，标准版只用旧版；0.5.1 起正式版和 Dev 都默认启用新版，仍可在「设置」切换。新版直接使用 [FrontAM 0.4.10](../Integration/FrontAM/README.md) 的迷你栏、弹出容器和完整播放页。删除自制快照、额外封面和曲线。迷你栏和播放页共用窗口内的 PlayerState 与本地图片缓存，所有窗口共用 PlayerStore。没有当前歌曲时显示上游的不可交互空栏。

FrontAM 在页面未激活、场景不活跃或开启减弱动态效果时会关掉部分动画。新版把弹出容器的活动状态和所属窗口的场景状态带到播放页。旧版是否因场景状态导致黑底和暂停突变仍待实测。播放和暂停的缩放按 FrontAM 各布局原有实现执行。

保留 Auraliva 的 TabView 和滚动收起设置，不引入 FrontAMNavigation 的 iPad 固定底栏策略。窄窗实测应覆盖正常和收起两种底栏位置，逐次检查标签栏缩小、迷你栏下移、点开、慢拖取消、快速收起和连续开合。暂停和播放时各试一次，比较封面边缘、落点、背景颜色及弹性。另测切歌、无封面、回前台和减弱动态效果。新版诊断只统计弹出状态变化，两个版本都可比较显示回调间隔、封面解码和内存。

以下为接入前的设计记录。逐项接口见[播放接口对照表](frontam-player-contract.md)。

## 取样版本与证据

- Auraliva `7823913` 继承 LosslessPlayer 的 [LibraryStore](../App/LibraryStore.swift)、[PlayerStore](../App/PlayerStore.swift) 和 [EnginePlayer](../App/EnginePlayer.swift)。用户体验过的 `auraliva-v0.4.0` 留作历史基线。正式对比应在同一个 0.5.0 Dev 构建中完成。
- NeoMusic [v0.3.4 的锁文件](https://github.com/Fab1e2000/NeoMusic/blob/de40176c2b53466acec3772e63466e21ce662c11/NeoMusic.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved)指定 FrontAM 0.4.10，提交 `967500f`。[状态转换](https://github.com/Fab1e2000/NeoMusic/blob/de40176c2b53466acec3772e63466e21ce662c11/NeoMusic/Features/Player/Integration/ReferencePlayerState.swift)、[迷你栏宿主](https://github.com/Fab1e2000/NeoMusic/blob/de40176c2b53466acec3772e63466e21ce662c11/NeoMusic/Features/Player/Integration/PlayerPopup.swift)与[完整播放页宿主](https://github.com/Fab1e2000/NeoMusic/blob/de40176c2b53466acec3772e63466e21ce662c11/NeoMusic/Features/Player/Integration/ReferenceNowPlayingView.swift)属于 NeoMusic。我们借鉴这些接线方式，保留本地曲库、文件授权与音频会话，不引入它的账号、在线曲库、推荐和混音实现。
- Apple Music 用于同机对照交互。Minidisc 的[迷你栏](https://github.com/Loriage/Minidisc/blob/b5bc7773a9e8703db2d1e9fde97ff49f6649bdc5/Minidisc/Views/Main/MiniPlayerAccessoryView.swift)根据可用空间调整信息量，[歌词页](https://github.com/Loriage/Minidisc/blob/b5bc7773a9e8703db2d1e9fde97ff49f6649bdc5/Minidisc/DesignSystem/Components/Lyrics/LyricsView.swift)在用户滚动期间暂停自动跟随。这两点列入小窗、大字号和手动翻词的对照项，不移植代码。完成同条件测量前，无法从体验判断卡顿来自哪一层。

## 按组件决定接入方式

下表中的“可直接调用”指有公开入口，仍需宿主提供真实状态。依赖以 [Package.swift](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Package.swift) 为准。

| 功能与产品 | 可用入口和限制 | Auraliva 的选择 |
| --- | --- | --- |
| 完整播放页 `FrontAMPlayer` | [FullScreenPlayerView](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/FullScreenPlayerView.swift) 可独立显示，接收 `PlayerState`、`PlayerServices`、初始面板、活动状态和关闭回调。默认转场修饰器为空 | **可直接调用**。先单独验证播放控制、封面和时钟。完整开合效果需再配 Popup |
| 迷你栏与开合 `FrontAMPopup` | [FrontAMPlayerPopup](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPopup/FrontAMPlayerPopup.swift) 挂在稳定的页面容器上，展开内容可替换。[封面过渡](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPopup/FrontAMPopupArtworkTransition.swift) 依赖 Popup 提供的转场目标 | **优先适配**。让一个容器独占开合、拖动、取消及底部空间。无曲目隐藏、手势冲突和完成事件需验证 |
| 歌词 `FrontAMPlayer` | [逐字渲染](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Lyrics/TimedLyricsRenderer.swift)、[歌词单元格](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Lyrics/NativeLyricCell.swift)及[歌词视图](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Lyrics/AppleMusicLocalLyricsView.swift)均为模块内部实现。公开的 `NativeLyricsFocusPreview` 是预览入口 | **随播放页验证**。保留本地 LRC 解析，补点词回调后再替换旧交互。若要把效果单独嵌入原歌词页，需要独立实现或扩展包接口 |
| 队列 `FrontAMPlayer` | [队列控件](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingQueuePage.swift)包含固定启用的 AutoMix，续播有能力开关。播放历史需要逐次事件 | **有条件适配**。先解决不支持的入口、索引安全和重复曲目身份。旧队列继续作为可用基线 |
| 封面与主题 `FrontAMCore` | 可单独使用。[Core 封面协议](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMCore/FrontAMArtworkProvider.swift)和 Player 的 `PlayerArtworkProvider` 是不同接口 | **复用本地缓存**。播放器先接后者。将来资料库需要前者时，两边仍共用同一份图片解码结果 |
| iPad 导航 `FrontAMNavigation` | [FrontAMTabs](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMNavigation/FrontAMTabs.swift)使用 UIKit `.tabSidebar`，依赖 Core。可对照 [NeoMusic 的标签组织](https://github.com/Fab1e2000/NeoMusic/blob/de40176c2b53466acec3772e63466e21ce662c11/NeoMusic/App/LibraryAppTabs.swift) | **延后独立评估**。先保留 SwiftUI `TabView` 与现有返回路径，再比较系统侧边栏和 FrontAM 对嵌套歌单、搜索重选的处理 |
| 资料库 `FrontAMPages` | [公开页面](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPages/FrontAMPagesAPI.swift)含专辑、艺术家、歌单、搜索，依赖 Core 和 Navigation。[歌单协议](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPages/Library/FrontAMPlaylistSource.swift)含在线详情、个人资料等语义 | **按页试用**。优先只读专辑详情。保留导入、重扫、收藏、歌单写入、模糊搜索和筛选后的播放顺序。跳过在线首页 |
| 整包 `FrontAM` | 汇总以上五个产品 | **不引入**。先按原型所需显式选取 Player 与 Popup，避免同时替换导航和页面 |

## 播放与窗口的分工

```mermaid
flowchart LR
    subgraph shared[应用内共享]
        L[LibraryStore] --> P[PlayerStore]
        P <--> E[EnginePlayer]
        P -->|曲目、队列、播放时钟| S[播放状态适配器]
        S -->|命令只转发一次| P
        L -->|本地元数据| S
        C[ArtworkCache]
    end
    subgraph scene[每个窗口独立]
        R[导航路径、弹层、当前面板]
        V[FrontAM 迷你栏与播放页]
        A[PlayerServices]
        V -->|收藏、跳转等操作| A
        A --> R
    end
    S -->|PlayerState| V
    V -->|播放控制| S
    A -->|按曲目 ID 读写| L
    A -->|请求图片| C
```

- **应用层**沿用 [AuralivaApp](../App/AuralivaApp.swift) 创建的两个 `@StateObject`。仅 `PlayerStore` 接收系统遥控和中断，负责播放、队列、预加载、进度存档和会话配置。新界面只读系统音量与输出状态，用户调音量走系统控件，保留引擎的直通音量。
- **适配层**建议独立放在 `App/Integrations/FrontAM/`。一个应用级 `@MainActor @Observable` 对象实现 `PlayerPlaybackSource`，以 `PlayerState(source:)` 暴露给视图。现有 Store 继续使用 Combine。适配器只缓存展示所需的值，不保存第二套播放顺序、收藏或播放意图。旧界面继续直接用 Store，业务模型无需导入 FrontAM。
- **窗口层**每个窗口保存自己的导航、展开状态、歌词或队列面板、拖动草稿及 `PlayerActions`。在 [LibraryView](../App/LibraryView.swift) 的窗口根部稳定创建宿主，切歌和缩放不重建它。歌词和封面服务可共享数据，窗口关闭时取消本窗口任务并释放回调。窗口 A 前往专辑只改变 A 的导航，在 B 暂停则两边都更新。
- **多窗口后续检查**。现有 `WindowGroup` 内容里有迁移、自动补全、资料库重整及离开活动状态时的存档。开放多窗口前验证订阅不会重复触发这些工作，必要时将一次性任务收回应用层。窗口失活只停该窗口的动画和预取，不暂停后台音频。当前多窗口能力尚未实测。

## 第一个 Dev 原型

**要回答的问题**是在同一首本地歌曲上，FrontAM 的封面衔接、手指反向移动时的响应和松手后的动画，能否比现有方案更接近用户喜欢的 NeoMusic，同时保持音频稳定。

1. **建立对照组**。Dev 启动时读取实验选择，默认沿用原版。两组共用同一份 Dev 资料库、授权和诊断。选择变更在下一次启动生效，避免为了切换实验界面重建活动窗口。先排除两组均存在的 0.5.0 基线问题。
2. **只验证播放页接口**。用真实 `PlayerStore` 和本地文件，在隔离的测试入口挂载 `FullScreenPlayerView`，由宿主提供 `onDismiss`。先查播放、暂停、跳转、切歌、锁屏同步、封面和失败回退。这一步还无法评价迷你栏与大封面的匹配转场。
3. **再验证整段转场**。实验组在与标签页同寿命的容器上安装 `FrontAMPlayerPopup`，注入同一个 `PlayerState` 和当前窗口的 `PlayerActions`。将 `expandedContent(active, dismiss)` 传来的值接到 `FullScreenPlayerView`，加上 `FrontAMPopupArtworkTransition()`。保留窗口现有导航。宽栏的歌词和队列快捷键也能请求打开对应面板，需与从播放页内进入的行为一致。
4. **只保留一个手势接收者**。实验组不挂载旧 `tabViewBottomAccessory`、`MiniPlayerReopenGesture`、[PlayerPresentation](../App/PlayerPresentation.swift) 和随之创建的 `PlayerCardDrag`。保留对照组全部路径。人手反向取消时恢复出发面板和封面，取消后再点一次即可打开或关闭。下拉歌词或队列到顶的同一次手势不得顺带收起播放页。
5. **决定是否开放试用**。优先通过包的公开接口解决差异。若需要调整包，只在固定版本上维护可单独审查的小改动，逐项测试下表。完整播放页的歌词与队列都在包内，无法通过外部参数逐一换回旧面板。若有差异尚未解决，回退整个播放页，保留原播放器作为日常入口。

| 切换前的差异 | 源码依据 | 处理与退出条件 |
| --- | --- | --- |
| 空曲库或当前曲目被删 | [原迷你栏](../App/LibraryView.swift)按 `hasCurrent` 隐藏。[Popup](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPopup/FrontAMPlayerPopup.swift#L60-L140) 固定 `isBarPresented: .constant(true)`，`isSuppressed` 只会使其变为空栏 | 先关闭展开内容，再隐藏空栏。验证从无到有时导航、列表位置和搜索输入都保留。若条件挂载重建标签页，需给包增加独立的栏可见性绑定 |
| 点词与拖进度的暂停语义不同 | 两者走同一 `seekPresentedProgress`，详见[交互对照](frontam-player-contract.md#跳转与歌词) | 提供独立点词回调。未解决前保留原行为，不能把所有跳转改成自动播放 |
| AutoMix、心动模式和历史 | 两套队列布局均启用 AutoMix。当前引擎支持特定格式无缝切歌，资料库只记录播放次数和最近一次时间 | 给队列增加能力开关，隐藏无实现的入口。禁用手势、菜单与辅助功能中的同一动作。不得把无缝播放标成混音 |
| 播放页带出的菜单 | `PlayerActions` 提供一组固定回调，完整页没有任意替换全部子页面的参数 | 对照当前收藏、添加到歌单、专辑、艺术家、音质路径及删除确认。缺少的本地操作应保留可达入口。关闭后再导航，取消关闭则撤销待跳转，不能靠固定延时 |

## 构建隔离与许可

- [工程配置](../project.yml)和 FrontAM 均以 iOS 27.0 为最低版本。Auraliva 当前用 Swift 5 语言模式，FrontAM 使用 Swift tools 6.2、Swift 6，内含 Swift 5 的 LNPopup 目标、Objective-C 和 GNU C++20 设置。先保留宿主语言模式，云端分别验证跨模块主线程隔离、链接、Metal 着色器、`Bundle.module` 和中英文资源。相同的最低版本只说明部署目标匹配。
- `FrontAMPlayer` 依赖 Core 和 MelismaControls。Popup 还使用包内修改过的 LNPopupUI 和 LNPopupController，并传递依赖 LNSwiftUIUtils 与 LNSystemMarqueeLabel。不要再额外安装另一份 LNPopup。本项目固定 MelismaKit 1.3.0（Auraliva 使用 MelismaFormats、MelismaModel 解析逐字歌词，FrontAM 使用 MelismaControls）；LNSwiftUIUtils 1.1.5、LNSystemMarqueeLabel 0.1.2 与 NeoMusic v0.3.4 的锁文件一致。SwiftPM 解析范围可能大于实际链接范围。
- [打包脚本](../tools/ci.py)通过 XcodeGen 生成同一工程，以 [project.frontam.yml](../project.frontam.yml) 在基础配置上加入 FrontAM 包；0.5.1 起正式版和 Dev 都使用这个工程，`AURALIVA_DIAGNOSTICS` 仅让 Dev 和模拟器测试编入诊断代码。运行时隐藏按钮不能移除已链接的依赖。
- 云端不能依赖 Windows 上的同级目录。建议固定上述提交，独立生成 Auraliva 自己的 `Package.resolved`，保存在不会被忽略的配置目录。每次生成 `.xcodeproj` 后还原到对应的工作区，再限制按锁文件解析。正式版和 Dev 都必须包含 FrontAM 的包引用、二进制、资源和许可声明。仅在获准后用项目的 GitHub Actions 手动验证，沿用[未签名 IPA 流程](ci-and-release.md)。
- 保留 LosslessPlayer 的 [MIT 正文](../LICENSE)和[两项鸣谢](../README.md#鸣谢)。按 FrontAM 的[第三方许可清单](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/THIRD_PARTY_NOTICES.md#L3-L21)，Core、Navigation、Pages 为 MIT 路径。Player 含 GPL-3.0 来源代码，Player 和 Popup 均链接 AGPL-3.0-only 的 MelismaControls，Auraliva 还直接链接同包的 MelismaFormats、MelismaModel 解析逐字歌词。Popup 自身的 MIT 代码与整包都不能消除这些传递依赖。接入时核对[播放器来源声明](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Resources/PlayerSourceNotices.txt)、[来源清单](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Resources/PlayerSourceManifest.json)和实际选用依赖的许可，保留修改记录。打包脚本要求两个渠道都带齐 FrontAM 资源与许可声明。各渠道的[源码与许可索引](source.md)列出了依赖版本和历史构建提交。
- **退出实验**可在正式版或 Dev 的「设置」选回原版播放器。移除依赖时还原基础工程配置和源文件清单。原型不变更资料库格式，不需要迁移或清空数据。正式版和 Dev 的容器各自独立。

## 验证顺序与判定

### 手机宽度先验收

在同一台 iPad Pro M4、同一系统、相同窗口大小、刷新率设置与本地曲目上交替跑 A 原版和 B 实验版。建议每组至少三轮，区分重启后首次打开和同一进程内反复开合。记录首轮是否已有封面缓存。回到迷你栏后，不能仅凭页面消失推断内存或图片已释放。

| 操作 | 关键观察 | 失败时优先定位 |
| --- | --- | --- |
| 点开、慢拖到一半再反向、快速甩动、连续开合十次 | 无双层迷你栏、白闪、黑帧、封面跳位和漏点。取消后能立即继续操作，音频不中断 | 手势归属、封面目标、实际完成与取消事件 |
| 播放和暂停各试一次切歌，拖进度时切歌，锁屏切歌后返回 | 每次命令只执行一次，旧拖动不会跳转新曲，锁屏、进度、封面一致 | 播放代次、时钟、异步加载 |
| 无封面、大封面、快速连切、同路径换图 | 只显示当前曲目的占位或封面，解码不阻塞开合，重复操作内存不持续增长 | 封面版本、缓存、任务取消 |
| 无缝连播、跨采样率、后台、来电、拔出耳机、切换 AirPlay | 沿用[真机验证](device-verification.md)要求，保持原播放路径、恢复与暂停规则 | Store 与系统会话，核查宿主是否重复接管 |
| 播放页切换歌词和队列，滚动到顶再下拉 | 手动翻词期间不被强制拉回，第一段滚动只回顶，控件位置稳定 | 滚动优先级、面板布局、当前行恢复 |

**性能记录**沿用 [30 秒诊断](../App/AnimationDiagnostics.swift)。分开记录回调间隔 P95、最大间隔、长间隔次数与总样本数、封面解码、内存起止值、成功开合和取消次数。长间隔按相邻显示周期较慢值的 1.5 倍判断。显示回调不等同于 GPU 实际出帧，动画更短也不保证手感更好。

[原版计时](../App/PlayerCardTransition.swift)与原播放页 body 计数不会自动覆盖新界面。FrontAM 的诊断包含面板切换和队列更新。`onContentActivityChange` 表示活动状态变化。[底层代理](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Vendor/LNPopupUI/Sources/LNPopupUI/Private/LNPopupProxyViewController.swift#L506-L526)在 will 阶段同步打开状态，did 阶段才回调完成，外层只公开了 `onClose`，打开完成在包内处理。建议两组都记录相同阶段的开始、完成和取消，交互拖动与松手后自动动画分开计时。未接通前相关数据标为“未采集”，不可填零或跨组比较。

**通过条件**为播放与操作无回归，窄窗手感经同机确认有改善，重复轮次中没有可复现的长间隔比例恶化或持续内存增长。发生错误跳转、音频中断、重复命令或无法重新打开时，暂停扩大接入范围。若出现卡顿，先区分解码、视图重算和转场，再决定是否需要 Profile。当前没有性能数字可供承诺。

### 再验证跨尺寸与导航

以可用区域的 pt 为单位。下列是当前 FrontAM 的实现边界，供测试时选择尺寸，不代表 Apple Music 的布局标准。

| 区域 | 边界与用例 | 期望 |
| --- | --- | --- |
| 迷你栏 | iPad 且水平尺寸为 regular 时，实际栏宽大于 0 且小于 560 走窄栏，其余走宽栏。compact 走手机布局 | 跨越 560，检查首次测量、标签栏收缩和宽栏快捷键。长标题、大字号下按钮可点 |
| [播放页](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingLayout.swift#L227-L243) | 宽至少 680 且高至少 580 进入平板布局。宽至少 860 且宽大于高时，[歌词与队列可分栏](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingContent.swift#L470-L489) | 在各边界两侧连续缩放、旋转、接近正方形。保留当前面板、歌词位置、进度和队列。封面页不强制分栏 |
| 导航与辅助功能 | 两窗口分别停留在专辑和搜索，切换语言、较大字号、VoiceOver、减弱动态效果和降低透明度 | 导航与焦点各自保留。播放和收藏同步。对比同尺寸下面板切换前后控件位置，不遮挡底栏 |
| 后续资料库 | 从搜索结果播放、打开专辑、按返回键、切换标签再返回 | 保留搜索文字、滚动位置、筛选后的队列顺序和歌单编辑入口 |

自动化先扩展 [现有转场测试](../UITests/PlayerTransitionPerformanceTests.swift)。保留原版断言，实验版单独绑定 `mini.trackTitle`、`player.dismiss` 等实际标识并观测完成事件。覆盖切换前后位置和取消后可操作性。当前 CI 选用 iPhone 模拟器，模拟器只覆盖流程，不能代替 iPad 窗口、刷新率和听感验证。

**后续决策顺序**为窄窗转场 → 歌词与队列的行为一致性 → 大窗分栏与多窗口 → 侧边栏与单页资料库。每一步都可以单独保留现有做法。若完整播放页可用而 Popup 的交互或开销不理想，可继续用原容器承载新播放页，单独改进原有转场。

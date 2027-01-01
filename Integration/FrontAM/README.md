# Auraliva 的 FrontAM 播放页与搜索栏

正式版、Dev 和模拟器使用 [FrontAM 0.4.10](https://github.com/Fab1e2000/FrontAM/tree/967500f61747bb9fd3527be5b793ec68f91830a2) 的 FrontAMCore、FrontAMPlayer、FrontAMPopup 和包内 LNPopupController、LNPopupUI。截至 2026-12-30 的本地改动记录在下列补丁、Package.swift 和 tools/frontam.py 中。保留原版权、GPL-3.0 原文、来源清单、FrontAM MIT 正文和第三方声明，随播放器资源包附带。MelismaKit 取自 [1.3.0](https://github.com/kmgcc/melismakit/tree/a8313e30cb41cde2d37487edbbe121c6defaf6fc)，使用 AGPL-3.0-only；FrontAM 使用 MelismaControls，Auraliva 使用 MelismaFormats 和 MelismaModel 解析逐字歌词。

- FrontAMPlayerPopup 提供迷你栏、点击和交互式下拉。FullScreenPlayerView 与它共用同一窗口的 PlayerState，FrontAMPopupArtworkTransition 负责封面衔接。Auraliva 提供标签栏、本地播放、歌词、封面缓存和资料库操作。
- language.patch 让播放器、队列、菜单与迷你栏读取应用的中英文资源。SwiftUI 使用所选语言的 locale，UIKit 和包内格式化文字按同一偏好读取对应的 lproj。
- 播放页的封面、歌词和队列保留上游 FavoriteButton，按钮读取和切换本地收藏。pin-menu.patch 新增独立的置顶查询和操作，播放页「更多」菜单继续使用图钉。队列行也使用 FavoriteMark。
- tools/frontam.py 从同版 FrontAMPages 的 LibraryComponents.swift 和 CollectionMenu.swift 提取原版 FavoriteMark、LibraryMenuItem、LibraryMenuSections 和 LibraryMenuContents 到生成包的 FrontAMCore。歌曲菜单沿用首组 ControlGroup，将快捷操作设为收藏和置顶。系统歌单封面使用 FrontAMCore 的 ArtworkView 和 .favorites。
- [NeoMusic v0.3.4 的 SongLibrary.orderedFavorites](https://github.com/Fab1e2000/NeoMusic/blob/de40176c2b53466acec3772e63466e21ce662c11/NeoMusic/Core/Library/LocalLibrary.swift#L477-L487) 由 NeoMusic 贡献者按 GPL-3.0 提供。2026-12-30，Auraliva 将该方法适配为 App/LibraryStore.swift 中的 Track 排序，使用本地 favoriteAddedAt。系统歌单用保留 ID 区分普通歌单，仅在首次升级时复制同名歌单的曲目。GPL-3.0 原文随应用提供。
- player.patch 只调整三种行为，涉及四个源文件。独立的点词回调保留暂停时点歌词续播，进度条跳转仍保留暂停。停用 CoreBluetooth 耳机型号查询，保留系统路由显示。隐藏两套队列布局里不支持的 AutoMix 和心动模式。
- lyrics-header.patch 在歌词和「继续播放」队列顶栏按实际布局测量触摸区域，让既有下拉手势优先于普通控件手势。队列只在可见歌曲信息行内优先，排除历史记录、列表正文与拖动排序。向切歌手势提供单栏及分栏下的封面、标题位置，保留原有点按动作。
- Dev 9.2 沿用 NeoMusic 的选曲顺序和按索引取曲方式，在 Auraliva 的 FrontPlayback 和 PlayerStore 中适配本地引擎。FrontAM 确认横滑后，先更新当前索引，再处理音频加载。待播列表按需读取，淡出期间沿用目标曲，加载失败或取消时恢复已加载的曲目。
- track-swipe.patch 只调整展开页的切歌判定。参考 Minidisc 的 TrackSkipSwipeModifier，以 FrontAM 当前页宽计算距离，慢划取 20 点加页宽的 30%，最多 110 点且不提高原阈值。同向快划超过 20 点后，按 0.2 秒预测能否超过 20 点加半页。歌词页只接收从封面或标题区域起手的横滑。保留原有跟手距离、回弹、拖动方向判定和迷你栏手势。
- lossless-icon.patch 将 `PlayerQualityIcon` 的 `.lossless` 分支接到包内 `FrontAMMedia.xcassets` 的 `LosslessMark` 模板图片；图片使用 Apple Music 的官方 Lossless 图形（与 Apple 支持页一致）。其他音质和本地文件仍使用声柱。
- lossless-badge-symbol.patch 将播放页音质标签的小图标改为 CoreGlyphsPrivate 的私有 SF Symbol `apple.music.lossless`（与 Library 的 `music.square.stack.fill` 同类调用方式）；音质弹窗继续使用大图 `LosslessMark`。
- dolby-icon.patch 增加 `PlayerAudioQuality.Kind.dolby`，并在同一 asset catalog 的 `DolbyMark` 模板图片上渲染；Dolby Atmos、Dolby Digital Plus 和 Dolby Digital 共用官方 Dolby 双 D 图形。
- quality-versions.patch 给 `PlayerAudioQuality` 增加版本列表和当前版本标识，给 `PlayerActions` 增加版本选择回调。多版本弹窗按各版本说明预留空间，宿主加载音源后更新标题、规格、播放路径和勾选。仅切换同曲音源时保持弹窗打开，切换到另一首歌时关闭。
- artwork-close.patch 保留 LNPopup 对封面外框与内部内容的缩放，只给大封面附加下拉松手后的纵向位移。普通和贴底位置共用[同一套采样](../../docs/artwork-close.md)。tools/frontam.py 生成的 _AuralivaCloseSamples.h 仅包含纵向偏移系数。小封面、没有手势、无有效匹配或开启减弱动态效果时走上游路径。
- Package.swift 声明两个播放器产品、FrontAMNavigation 和必要依赖。包内沿用 FrontAM 的 LNPopup 目标。MelismaKit 1.3.0 固定到提交 a8313e3；LNSwiftUIUtils 1.1.5、LNSystemMarqueeLabel 0.1.2 与 NeoMusic v0.3.4 的锁文件一致。
- tools/frontam.py 在云端准备固定版本，核对补丁文件范围，复制原版资源与许可。0.5.1 起正式版和 Dev 都使用包含 FrontAM 的工程；Dev 额外开启 AURALIVA_DIAGNOSTICS。
- Auraliva 直接链接同一 MelismaKit 的 MelismaFormats 和 MelismaModel，用 LyricsParser 解析 Enhanced LRC（A2）等逐字歌词，把词时间映射给 FrontAM 已支持的 PlayerLyricWord；FrontAM 的歌词页、手势和滚动不变。普通行级 LRC 和纯文本仍走原有的行级解析。

## 主页的播放器入口

主页的圆形落点由窗口和可见区域决定。开启「减弱动态效果」时，FrontAM 沿用原有的动画设置，原生下拉收起也保留该落点。空栏的读屏提示仅在主页根页以外启用。

2026-12-30，Auraliva 在固定的 FrontAM 0.4.10 和随包 LNPopupController 上增加 `home-anchor.patch`，最后应用。FrontAMPlayerPopup 仍持有唯一的底栏与展开状态。主页根页让宿主关联本窗口的圆形封面，停用原栏的显示、命中与辅助功能。LNPopup 的打开和关闭动画分别把封面和内容外框换算到同一个圆，过渡图像来自所选歌曲。圆形落点不叠加只为底栏测得的纵向补偿。其他页继续使用原来的普通与贴底落点，原生封面内外层缩放、手势识别与弹簧参数保持原样。跨标签的封面移动、离线选歌、头像与颜色网格由 Auraliva 宿主提供。未引入其他第三方依赖或歌曲素材。

2026-12-31，`home-anchor.patch` 在收回主页时对封面过渡视图的最外层做圆形裁切，让暂停缩放的图层和淡入的图像共享相同边界。仅在有主页落点和封面过渡视图时，宿主才观察这次收起。封面和可选的内容面板实际到位后，宿主通过原动画的完成回调恢复交互。普通迷你栏、贴底栏、下拉手势与队列顶栏的处理不变。

## Build 10 起搜索栏

NeoMusic 0.3.4 的 LibraryDetailNavigation 使用 FrontAMNavigationStack 和 FrontAMNavigationChrome，锁定版本同为 FrontAM 0.4.10。开启「使用新版搜索栏」后，Auraliva 的 LibrarySearchBar 直接调用该版本的 librarySearchable。按 LibraryListPages、PlaylistsPage 和 PlaylistDetailView 的调用方式，歌曲页固定使用 stacked，艺术家、专辑和歌单索引只在常规宽度使用 stacked，详情页沿用系统位置。Auraliva 原本支持搜索的专辑详情、最近播放和置顶也保留入口。筛选范围、匹配、编辑和播放行为仍由本地页面负责。0.5.1 起正式版和 Dev 都默认开启，可在设置中关闭。

search-host.patch 为现有 SwiftUI NavigationStack 提供只绑定搜索的入口，并且只移除当前页面自己的搜索控制器。原有导航标题、工具栏、缩放转场和底栏搜索页不交给 FrontAM。添加歌曲沿用 FrontAMPages/Library/AddPlaylistMusicView.swift 的常显搜索栏。打包工具直接提取该文件的 navigationBarBehavior 和 NavigationBarBehaviorBridge，仅将扩展公开给宿主。

## 许可与对应源码

正式版和 Dev 版均包含 FrontAM。FrontAM 原创部分使用 MIT，源自 MeloX 的播放器代码保留 GPL-3.0，MelismaKit（MelismaControls、MelismaFormats、MelismaModel）使用 AGPL-3.0-only。GPLv3 与 AGPLv3 第 13 条允许二者组合分发，各部分保留相应条款。切换播放器不会从安装包中移除这些组件。

播放器资源包中的 FrontAM-LICENSE.txt 保存 FrontAM 的 MIT 正文。GPL-3.0.txt、PlayerSourceNotices.txt、PlayerSourceManifest.json 保存播放器许可及来源。FrontAM-ThirdParty.txt 包含 MelismaKit 声明、AGPLv3 全文、LNSwiftUIUtils 和 LNSystemMarqueeLabel 的 MIT 声明。LNPopupUI-LICENSE.txt 和 LNPopupController-LICENSE.txt 分别保存两份随 FrontAM 提供的 MIT 原文。

Apple Music 的 Lossless 大图使用 Apple 的官方 Lossless 图形作为模板图片；播放页小徽标使用 CoreGlyphsPrivate 的私有 SF Symbol `apple.music.lossless`。版权归 Apple Inc. 所有，不适用 Auraliva 的 MIT 许可。Dolby 双 D 图形同样不是 SF Symbols，版权归 Dolby Laboratories 所有，Auraliva 仅将其作为杜比音质标记的模板图片使用。

解压 IPA 后，打开 Payload/Auraliva.app/SOURCE.txt 即可获取该次构建的确切源码、依赖和构建说明。GitHub Actions 的构建摘要提供相同链接。

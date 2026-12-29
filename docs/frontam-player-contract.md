# FrontAM 播放接口对照表

[返回架构与原型方案](auraliva-frontam-architecture.md)

以下对照 FrontAM 0.4.10 的 [PlayerPlaybackSource](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Shared/PlayerContracts.swift#L260-L323) 和 Auraliva 的 [PlayerStore](../App/PlayerStore.swift)、[Track 与队列规则](../App/Track.swift)。上游协议声明了 **25 个属性和 17 个方法**，部分已有默认实现。首版 [Dev 适配器](../App/FrontPlayback.swift)与[包补丁](../Integration/FrontAM/player.patch)另加独立点词方法。下表保留原始设计和回归目标，尚待云端和真机验证。

## 读取状态

| 协议属性 | 值从哪里来 | 一致性要求 |
| --- | --- | --- |
| `tracks`、`currentTrack`、`currentQueueIndex` | 以 `queuedTracks` 构建可用曲目数组，用 `current.id` 在同一数组定位。取最新资料库元数据 | `PlayerTrack.id` 用 `Track.id.uuidString`。歌名、艺术家、专辑、时长和本地封面分别映射。没有当前项时用 `nil` 与 `-1`，禁止访问失效下标。当前曲目仍在但已失效时保留错误与暂停状态，不冒选第一首 |
| `playbackGeneration` | 建议在成功加载及 `advancePreloadedTrack` 接管处提供单调递增的只读序号 | 同曲重新装载也要区分。收藏变化、资料库重整、失败的加载、普通 seek 和单曲循环回零不产生新装载。默认值 0 无法区分同曲重载 |
| `isPlaying` | 读 `playing`。写入时直接与 Store 当前意图比较，有曲目且值确实变化时调用 `resume()` 或 `pause()` | 重复设为 true 不得反转为暂停。界面不提前宣称播放成功，失败听从 Store 状态 |
| `isLoading`、`issue` | 错误取 `errorMessage`。当前没有公开的加载状态，建议在 Store 提供与实际加载请求关联的只读状态 | `prepareForLoad` 可能延后执行。覆盖成功、失败、被下一请求取代和停止。旧请求结束不清空新请求。不能把暂停、扫描或等待封面当作加载音频 |
| `duration`、`progress`、`timelineAnchor` | 时长沿用现有播放页的有效 `Track.duration` 作为展示值，实际 seek 由引擎限幅。进度为 `clock.position` 秒，时间锚点见下节 | 过滤无穷和非数值，未知时长禁用拖动。若标签时长偏离音频，后续优先暴露引擎实际时长 |
| `isShuffled`、`repeatMode` | `shuffle` 和 `RepeatMode` 的 off、all、one 逐项映射 | 保留 `QueueOrdering.context`，关闭随机时由 Store 恢复原顺序 |
| `canPlayNext`、`canPlayPrevious` | 从当前曲目、可用队列、循环方式和 Store 的手动切歌行为推导 | 上一首超过 3 秒可回零。关闭循环且越过边界时现有 `skip` 会暂停回零，直接禁用按钮会改变行为。按钮是否可操作和是否有相邻封面分开处理 |
| `previousInOrder`、`nextInOrder` | 由 `PlaybackQueue.next` 和队列快照产生 `PlayerAdjacentTrack`，索引是完整可用队列下标 | 手动切歌在循环非 off 时可绕回。无相邻项不伪造封面。回到本曲开头的动作不能提前显示另一首 |
| `upcoming`、`upcomingQueueEntries`、`upcomingQueueVersion` | 按 `upcomingTracks` 产生行和绝对下标。`PlayerQueueVersion` 包含版本、当前下标、循环方式 | 维持现有队尾截断规则。顺序、可用性或影响行展示的内容变化时更新快照。进度采样不改变列表版本 |
| `visualHandoff`、`isCrossfadeEnabled` | 分别为 `nil`、`false` | `EnginePlayer` 的同格式预加载不会产生两路音频混合的展示时间线 |
| `canAutomaticallyContinue`、`isAutomaticContinuationEnabled`、`automaticContinuationDescription` | 两个标志均为 `false`，说明使用本地队列文案 | 不请求在线推荐。自动播放已有队列的下一首继续由 Store 负责 |
| `playbackHistory` | 使用协议默认空数组 | `playCount`、`lastPlayed` 无法还原逐次播放的事件 ID 和顺序。原“最近播放”保留在资料库 |

### 订阅与播放时钟

[应用入口](../App/AuralivaApp.swift)持有 Combine 的 `ObservableObject`，FrontAM 的 `PlayerState` 要求 Observation 的 `Observable`。适配器由应用持有，首次订阅即读一次现状。用可观察的存储属性分别表示当前曲目、播放状态、队列快照、时钟和资源修订号，订阅令牌及缓存不参与视图观察。只在读取相应字段的视图中触发更新。

1. 订阅 `PlayerStore` 的当前项、播放状态、队列、循环、随机和错误，以及 `LibraryStore.snapshot`。`@Published` 在赋值前通知。将同一轮同步变更合并后在主执行器重新取值，检查曲目和下标一致再发布。异步加载期间允许暂时没有对应下标，禁止用新队列下标操作旧曲目。
2. [引擎](../App/EnginePlayer.swift)的 `currentTime` 由 Store 在播放时约每 0.5 秒采样。单独观察 `PlaybackClock`，为有效采样记录同一时刻的系统运行时间。`PlayerTimelineAnchor` 使用 `baseElapsed`、`hostTimestamp`、`rate` 与 `duration`，播放时速率为 1，暂停为 0。可见控件在两次采样之间按经过的时间估计位置，由下次真实采样纠偏。协议默认速率为 0，会导致显示停在采样点。
3. 播放、暂停、跳转、系统中断、回前台、重载和无缝接管时重新校准。若返回前台时样本已过时，先请求 Store 读取一次当前值。不要用旧秒数配新时间戳。进度草稿在窗口内保存，取消或切歌即丢弃。进度刷新不得重算整个曲库、解析歌词或重建队列。
4. `reconcileLibrary` 也会重新赋值 `current`，不能只数发布次数判断切歌。建议以成功加载事件提供代次，保留曲目 UUID、队列版本与资源版本各自的用途。只读信号如需修改 Store，应独立提交并补回归用例，避免修改音频传输、预加载或存档逻辑。

## 写入命令

| 协议方法 | 交给现有逻辑 | 风险与边界 |
| --- | --- | --- |
| `togglePlayback()` | 当前项有效时调用一次 `toggle()` | 当前项为空时不触发 Store 的“播放第一首”分支。一次点击只走一个入口 |
| `seek(to:)`、`seekPresentedProgress(to:)` | 有限秒数交给 `seek(_:)`，没有混音目标时两条时间线相同 | 保持原暂停状态。点歌词另行处理，见下节 |
| `next()`、`previous()` | `skip()`、`skip(backwards: true)` | 手动切歌保留播放或暂停。区分 3 秒整和大于 3 秒。单曲自然结束由已有 `onFinish` 处理 |
| `skip(toQueueIndex:)` | 校验目标后按当前播放状态选曲。原封面滑动调用有方向的 `skip` | [FrontAM 滑动](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingTrackSwipe.swift)只传目标下标。两首循环时前后目标相同，无法仅凭下标还原方向。Dev 沿用上游的滑动目标下标，按键仍调用本地上一首回零规则。两个入口的行为可能不同 |
| `playFromQueue(at:)` | 用绝对下标解析曲目，调用 `load(track)` | 点选队列行明确开始播放。与暂停时按下一首保持暂停的语义不同 |
| `enqueue(_:next:)` | UUID 反查最新可用曲目，调用 `enqueue(_:next:)` | 插到下一首或末尾，去重与空队列行为由 Store 处理，不预先改动数组 |
| `toggleShuffle()`、`cycleRepeatMode()` | `toggleShuffle()`、`cycleRepeat()` | 不直接重排界面数组，持久化和预加载失效仍由 Store 决定 |
| `moveUpcomingQueueItems(fromOffsets:toOffset:)` | 将相对偏移直接交给 `moveUpcoming(from:to:)` | Store 内部已换算起点并调整移除后的插入位置，调用方不再减一 |
| `removeFromQueue(at:)` | 以完整可用队列下标构造 `IndexSet`，调用 `removeQueue(at:)` | 仅接受仍在待播区的行。禁止用绝对下标调用 `removeUpcoming` |
| `playFromHistory(_:)`、`clearPlaybackHistory()`、`enqueueHistoryEvent(_:next:)` | 空历史可沿用协议默认实现 | 隐藏无数据操作。不得误删资料库的播放统计 |
| `toggleCrossfade()`、`toggleAutomaticContinuation()` | 保持功能关闭，界面不提供这些动作 | 前者在[窄版](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingQueuePage.swift#L121-L138)和[宽版](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingQueuePage.swift#L211-L232)均写有 `isEnabled: true`，仅返回 false 仍会留下无效按钮 |

### 队列索引与过期操作

[FrontAM 删除](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingQueueList.swift#L699-L710)与[点播](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingQueueList.swift#L1378-L1381)先按行 ID 找出最新的 `entry.queueIndex`。[移动](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingQueueList.swift#L1516-L1527)按当前待播条目查找源行与目标邻居，返回相对偏移。NeoMusic 的[转接方法](https://github.com/Fab1e2000/NeoMusic/blob/de40176c2b53466acec3772e63466e21ce662c11/NeoMusic/Features/Player/Integration/ReferencePlayerState.swift#L203-L209)也分别处理这两种索引。

以完整队列 `[A, B, C, D, E]` 正在播放 B 为例，待播区为 `[C, D, E]`。每行从同一初始状态独立执行。

| 用户操作 | FrontAM 参数 | Store 的预期结果 |
| --- | --- | --- |
| 点击 D | `playFromQueue(at: 3)` | D 开始播放，E 待播 |
| 左滑移除 D | `removeFromQueue(at: 3)` | `[A, B, C, E]`，B 的进度不变 |
| 将 C 移到 E 后 | 相对源 0，目标插槽 3 | `[A, B, D, E, C]`，B 仍是当前曲 |
| 将 E 移到 C 前 | 相对源 2，目标插槽 0 | `[A, B, E, C, D]` |
| 在拖动 D 时重扫使 D 失效 | 找不到原行 ID | 取消本次修改并刷新，不能转而移动 E |

`PlayerQueueEntry.id` 表示队列中一次出现，`PlayerTrack.id` 表示歌曲。`setQueue` 去重，但 `QueueOrdering.applyPlay` 直接接收数组。仅在确认无重复时复用曲目 UUID 作为行 ID，重排后保持稳定。遇到重复且无法确认正在播放哪一次时，先保留旧队列入口。不能每次渲染都创建新 UUID，也不能自行删掉重复项。

命令进入主执行器后，同步核对展示快照、当前代次、可用队列和边界，验证与写入之间不挂起。若仅收到过期的下标而没有发起时的身份，事后做范围检查无法保证同一首。跨异步边界的操作需在手势起点记录身份和版本，变化时取消或重新解析。包内没有传出足够信息时，需要给对应回调补参数，先不要开放有歧义的写入。

## 跳转与歌词

[原播放页](../App/NowPlayingView.swift)将拖动交给 `seek`，点带时间戳的歌词交给 `playLyric(in:at:)`，后者在暂停时恢复播放。FrontAM 的[进度条](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingControls.swift#L407-L461)与[歌词页](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingLyricsPage.swift#L145-L166)均调用 `seekPresentedProgress(to:)`。[点词手势](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Lyrics/NativeLyricsScrollInteraction.swift#L208-L216)只传行时间。

建议在播放页服务中增设可选的歌词点击回调，携带展示曲目 ID、代次和秒数。确认仍为当前播放实例后调用 `playLyric`。保留普通拖动只跳转的行为。歌词页也能拖进度，不能凭所在面板或秒数恰好等于歌词时间来猜来源。

| 本地输入 | 转换为 `PlayerLyrics` | 验收 |
| --- | --- | --- |
| 空文本或无文件 | 空对象，不配置 `importFile` | 无在线查询，无虚假歌词入口 |
| 纯文本 | `lines` 为空，仅提供 `plainText` | `isTimed` 由行数组是否为空决定。纯文本可阅读，不滚动高亮或跳转 |
| 普通 LRC | 复用 `ParsedLyrics.load` 和 `LyricsLine.parse`。按解析后的顺序分配稳定整数行 ID，时间单位为秒，`words` 为空 | 保留多时间戳、重复行和 offset。`[offset:+500]` 与 `[00:10.00]` 得到 9.5 秒，只应用一次偏移 |
| 时间行混有无时间行 | 首版保留原完整歌词入口，以免漏字。新面板在能保留所有行之前以纯文本显示，或继续沿用原面板 | 不将无时间行强行设成 0 秒，不凭换行推断翻译。正式切换前保留已有时间行可点能力 |
| 逐字或翻译 | 未来有实际起止时间时再填 `PlayerLyricWord(text:start:end:)`，有可靠的行对应关系才填 `translation` | 现有解析器提供行时间。原型可用自编的短测试文本验证渲染，不把均分的时间当真实逐字数据 |

[歌词加载模型](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/NowPlaying/NowPlayingLyricsModel.swift)按曲目、服务身份和修订号缓存。保持 `PlayerLyricsSource` 实例稳定，`revision` 读取可观察的歌词内容版本。按请求 ID 取本地文本，后台解析后再核对版本和取消标记。同一 ID 重扫更新歌词可重新加载，切到下一曲后迟到的旧结果不能覆盖当前行。

## 封面、菜单与诊断服务

按 [PlayerServices](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Shared/PlayerServices.swift) 和 [PlayerActions](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Shared/PlayerActions.swift) 注入，避免视图直接读写文件、启动网络请求或持有第二个播放器。

| 接口 | 接入策略 |
| --- | --- |
| `PlayerArtworkProvider.cached` / `displayFallback` | `coverURL` 解析为已存在的本地缩略图地址。请求宽高已经是像素，避免再次乘屏幕倍率。按 [ArtworkCache](../App/ArtworkCache.swift) 的 240、540、700 像素档位选择。`cachedImage` 命中合适尺寸才作为正式结果，`bestCachedImage` 可临时填补同一封面。更大请求受现有源图上限约束 |
| `load` / `prefetch` / `prepare` / `prepareQueue` | 走共享异步加载和进行中的任务合并。`artworkLoadID` 包含曲目身份和封面版本。同路径换图时失效所有档位并通知视图重取。仅预取当前、相邻和可见行，优先保证当前曲。拒绝非本地 URL，缺图显示占位，不自动启动 MusicBrainz |
| `isFavorite` / `toggleFavorite` / `addToPlaylist` | 反查最新 Track，收藏使用 `LibraryStore.toggleFavorite` 并同步其他窗口。添加歌单复用已有选择器，避免两次提示或写入失败后仍提示成功 |
| `openAlbum` / `openArtist` / `artistNames` / `openNamedArtist` | 保留 `albumID` 分组和多艺术家选择。根据发起操作的窗口路由，收起后打开相应页面。失效实体不跳转 |
| 音质与附加操作 | 从实际播放文件的属性和 `pathAssessment` 显示音质与播放路径。同一录音的本地音质版本由音质弹窗列出并调用宿主，选择后切换文件且保留队列身份。不伪造在线音质切换、相似歌曲、电台或在线设置 |
| 本地化与 `PlayerDiagnostics` | [包内本地化](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Localization.swift)经 `String(localized:bundle:)` 取模块资源，切换 SwiftUI 环境语言后须逐项验证两种语言是否一致。诊断只接 Dev 的本地记录，按[验收方案](auraliva-frontam-architecture.md#验证顺序与判定)区分开合、面板切换和列表更新 |

## 最先补的自动化用例

保留 [现有播放测试](../Tests/PlaybackTests.swift)。首版已在[迷你栏稳定性测试](../Tests/MiniAccessoryStabilityTests.swift)和[动画采样测试](../Tests/AnimationDiagnosticsTests.swift)中补充部分用例。以下列出完整测试目标。

1. 同一主线程更新中切换曲目并重排，观察不到“旧封面配新标题”的组合。相同 ID 重载代次加一，收藏和进度更新不改变代次。连续设两次播放只调用一次恢复。
2. 注入可控时间。基准为 12 秒、运行时间 100 秒，播放速率 1 时在 100.25 秒显示 12.25 秒。暂停时保持 12 秒，超时长时限幅。进度采样不会重建队列。
3. 分别覆盖播放和暂停时的拖动、取消、点词，旧曲延迟回调和无缝接管。暂停点词只恢复一次，暂停拖动不恢复。
4. 按队列表逐项断言，另测首尾、单首、两首循环、3 秒边界、随机还原、重扫失效与旧下标。验证每次手势最多发出一条对应命令。
5. 模拟文件授权失败、加载被取代、同路径换图、歌词重扫和默认离线。检查旧结果丢弃、失败可恢复、未额外请求网络。关闭一个窗口后不再收到它的操作回调。

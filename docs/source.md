# Auraliva 对应源码和第三方许可

## 获取某个 IPA 的源码

1. 0.5.1 起，直接打开构建摘要中的「本次构建源码」，或解压 IPA 后打开 `Payload/Auraliva.app/SOURCE.txt` 中的链接。也可以打开下载 IPA 的 [GitHub Actions 任务](https://github.com/ngbyspy/Auraliva/actions/workflows/ipa.yml)，点击该次构建的提交号，在提交页选择 **Browse files → Code → Download ZIP**。也可以用 Git 检出该提交。请按任务的提交号取源码，同一版本号可能有多次构建。
2. 该提交包含应用源码、资源、工程配置、依赖补丁和构建脚本。外部依赖按下表中的提交获取。GitHub 源码归档不含构建时下载的外部依赖。
3. 0.5.1 使用 Xcode 27、XcodeGen 和 uv。[手动打包流程](ci-and-release.md)调用 [tools/ci.py](../tools/ci.py)，由 [tools/frontam.py](../tools/frontam.py) 取出固定的 FrontAM 源码，在生成的副本上应用 [Integration/FrontAM](../Integration/FrontAM) 中的补丁和包清单。XcodeGen 读取 [project.frontam.yml](../project.frontam.yml) 生成工程，SwiftPM 解析固定版本的依赖。最后用 Auraliva Scheme 和 Release 配置构建设备包，关闭代码签名，加入许可证并生成 IPA 和校验文件。
4. 历史版本的工程及脚本可能不同。以对应提交下的 `.github/workflows/ipa.yml` 和 `tools/` 为准。任务提交工具只面向本项目仓库，下载和阅读源码无需提交构建。

## 组件及许可

[LosslessPlayer](https://github.com/iskerwin/LosslessPlayer/tree/1311b68054bb8cbc7401b87cabce7fb8113bcb39) 的原始版权声明和 MIT 正文保留在 [LICENSE](../LICENSE)。Auraliva 自有代码同样按 MIT 提供。版本和改动日期见 [CHANGELOG](../CHANGELOG.md)、[播放器修改记录](../Integration/FrontAM/README.md)及对应的提交历史。

包含播放器的组合应用按 [GPLv3](licenses/GPL-3.0.txt) 分发，其中 MelismaKit（MelismaControls、MelismaFormats、MelismaModel）继续适用 [AGPLv3](licenses/AGPL-3.0.txt)（仅第 3 版）。两份许可的第 13 条允许这种组合。各 MIT 组件保留原有授权。早期记录中的“仅供个人使用”描述当时的构建用途，不增加许可限制。正式版和 Dev 版从 0.5.1 起均包含播放器组件，即使在设置中关闭新版播放器也一样。

| 组件及固定源码 | 许可与修改说明 |
| --- | --- |
| [NeoMusic v0.3.4 收藏排序](https://github.com/Fab1e2000/NeoMusic/blob/de40176c2b53466acec3772e63466e21ce662c11/NeoMusic/Core/Library/LocalLibrary.swift#L477-L487) | NeoMusic 贡献者，[GPLv3](licenses/GPL-3.0.txt)。2026-12-30，0.5.4 将 SongLibrary.orderedFavorites 的曲目类型适配为 Auraliva Track。收藏时间保存在本地资料库，首次复制同名歌单由 Auraliva 处理。 |
| [FrontAM 0.4.10](https://github.com/Fab1e2000/FrontAM/tree/967500f61747bb9fd3527be5b793ec68f91830a2) | 原创部分按 [MIT](licenses/FrontAM-MIT.txt) 授权。源自 MeloX 的播放器代码保留 GPLv3，见[上游声明](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/THIRD_PARTY_NOTICES.md)和[来源清单](https://github.com/Fab1e2000/FrontAM/blob/967500f61747bb9fd3527be5b793ec68f91830a2/Sources/FrontAMPlayer/Resources/PlayerSourceManifest.json)。 |
| [Apple Music Lossless 图形](https://support.apple.com/en-tm/guide/iphone/iph14e213417/ios) | Auraliva 的无损音质大图使用 Apple 的官方 Lossless 图形作为模板图片；播放页音质标签的小图标使用 CoreGlyphsPrivate 的私有 SF Symbol `apple.music.lossless`。版权归 Apple Inc. 所有，不适用 MIT；该图形不是公开 SF Symbol。 |
| [Dolby 双 D 图形](https://support.apple.com/en-asia/guide/iphone/iphac459a29e/18.0) | Auraliva 的杜比音质标记使用官方 Dolby 双 D 图形作为模板图片。版权归 Dolby Laboratories 所有，不适用 MIT；该图形不是 SF Symbol。 |
| [MelismaKit 1.3.0](https://github.com/kmgcc/melismakit/tree/a8313e30cb41cde2d37487edbbe121c6defaf6fc) | Auraliva 使用 MelismaFormats、MelismaModel 解析逐字歌词，FrontAM 使用 MelismaControls。版权归 MelismaKit 贡献者所有，适用 AGPL-3.0-only，见[第三方声明](https://github.com/kmgcc/melismakit/blob/a8313e30cb41cde2d37487edbbe121c6defaf6fc/NOTICE)。 |
| [LNPopupUI 和 LNPopupController](https://github.com/Fab1e2000/FrontAM/tree/967500f61747bb9fd3527be5b793ec68f91830a2/Vendor) | 采用 FrontAM 随附版本，见[两份 MIT 原文](licenses/LN-dependencies.md)和[本地改动](../Integration/FrontAM/README.md)。 |
| [LNSwiftUIUtils 1.1.5](https://github.com/LeoNatan/LNSwiftUIUtils/tree/181a95b992f84d99a14c562c86e8ebef3cbcdca9) 和 [LNSystemMarqueeLabel 0.1.2](https://github.com/LeoNatan/LNSystemMarqueeLabel/tree/a87c80c36e8cc84f05a691da33c838a8e93015f6) | [MIT 声明](licenses/LN-dependencies.md) |

0.5.5 起，主页的构图、选歌和本机资料由 Auraliva 实现。[主页转场补丁](../Integration/FrontAM/home-anchor.patch)给 FrontAM 0.4.10 的弹出播放器和随包 LNPopupController 增加当前窗口内的圆形封面位置。主页与其他标签共用原有播放页、手势和队列。头像、封面与曲目取自本机，未增加第三方素材或依赖。

## 历史 IPA

### 正式版 0.5.5

[正式版源码](https://github.com/ngbyspy/Auraliva/tree/auraliva-v0.5.5)使用 Git 标签 `auraliva-v0.5.5`。应用代码、工程配置、资源、依赖和测试与 [Dev Build 38 的源码](https://github.com/ngbyspy/Auraliva/tree/10cee62c69a02ff2d034e08e82c5238523d14922) 相同。正式版通过 `standard` 渠道使用 `com.spy.auraliva` 和正式图标，关闭开发版动画诊断。

### 正式版 0.5.4

[正式版源码](https://github.com/ngbyspy/Auraliva/tree/auraliva-v0.5.4)使用 Git 标签 `auraliva-v0.5.4`。应用代码、工程配置、资源、依赖和测试与 [Dev Build 23 的源码](https://github.com/ngbyspy/Auraliva/tree/816c4045b6c3ec2bf99e9add9b389e594cfa584d) 相同。正式版通过 `standard` 渠道使用 `com.spy.auraliva` 和正式图标，关闭开发版动画诊断。

### 正式版 0.5.3

[正式版源码](https://github.com/ngbyspy/Auraliva/tree/auraliva-v0.5.3)使用 Git 标签 `auraliva-v0.5.3`。应用代码、资源、依赖和测试与 [Dev Build 21 的源码](https://github.com/ngbyspy/Auraliva/tree/056f41d4a7d24e226d23f6c98aa586d78c3e095d) 相同。工程版本升至 0.5.3，正式版通过 `standard` 渠道使用 `com.spy.auraliva` 和正式图标。

### 正式版 0.5.2

[正式版构建 52520474808](https://github.com/ngbyspy/Auraliva/actions/runs/52520474808)（`standard`）对应 [716b89d](https://github.com/ngbyspy/Auraliva/tree/716b89dfa43d1b2dd24e7dfedc661071f037bab7)。可通过 Git 标签 `auraliva-v0.5.2` 查找该版源码。当时构建分支名为 `build/auraliva-0.5.1`，工程的 `MARKETING_VERSION` 仍为 `0.5.1`。此编号更正仅适用于这一次正式版构建。同一提交的 Dev Build 20 使用独立的应用标识。

### 0.5.1 之前的构建

下表按构建任务记录列出 0.5.1 之前的 IPA。0.4.0 首包未接入 FrontAM。0.5.0 Dev 3 使用 FrontAM 播放器和 MelismaControls，从 Dev 4 起增加弹出层和 LN 依赖，均可使用上表的固定源码与许可。各版的本地修改以表中对应提交为准。任务产物到期后仍可按提交号获取源码。

| 构建任务 | 源码提交 |
| --- | --- |
| [Auraliva-Dev-0.5.0-build11](https://github.com/ngbyspy/Auraliva/actions/runs/52260727153) | [4d091404](https://github.com/ngbyspy/Auraliva/tree/4d091404852ce2613b11ecddb686768b960f4217) |
| [Auraliva-Dev-0.5.0-build10](https://github.com/ngbyspy/Auraliva/actions/runs/52253737352) | [2e8b35f1](https://github.com/ngbyspy/Auraliva/tree/2e8b35f19a531a96b2ffa0feb90b690849f5227c) |
| [Auraliva-Dev-0.5.0-build9.3](https://github.com/ngbyspy/Auraliva/actions/runs/52252043764) | [84c1571c](https://github.com/ngbyspy/Auraliva/tree/84c1571c0dbcf8b5587a574fed68c47bdae56112) |
| [Auraliva-Dev-0.5.0-build9.2](https://github.com/ngbyspy/Auraliva/actions/runs/52238683497) | [f633b8d5](https://github.com/ngbyspy/Auraliva/tree/f633b8d5cacfb557d9c292dec732aa1604db9326) |
| [Auraliva-Dev-0.5.0-build9.1](https://github.com/ngbyspy/Auraliva/actions/runs/52228270086) | [58376515](https://github.com/ngbyspy/Auraliva/tree/58376515a7f8586a8e567e5b769567a196650ea6) |
| [Auraliva-Dev-0.5.0-build8.1](https://github.com/ngbyspy/Auraliva/actions/runs/52173363340) | [8edd9caa](https://github.com/ngbyspy/Auraliva/tree/8edd9caad23e31a8fdfb35c6e982a64d667342ec) |
| [Auraliva-Dev-0.5.0-build9](https://github.com/ngbyspy/Auraliva/actions/runs/52168595241) | [ca1a74c0](https://github.com/ngbyspy/Auraliva/tree/ca1a74c0c0588bc3642b28340921447bc42aac3c) |
| [Auraliva-Dev-0.5.0-build8](https://github.com/ngbyspy/Auraliva/actions/runs/52161214145) | [d8c2f5ed](https://github.com/ngbyspy/Auraliva/tree/d8c2f5ed2135f3750e6a452e2c5e479590f25d02) |
| [Auraliva-Dev-0.5.0-build7](https://github.com/ngbyspy/Auraliva/actions/runs/52152703112) | [52d459bd](https://github.com/ngbyspy/Auraliva/tree/52d459bdf2dedaa0bbec6695832268aec5c52d63) |
| [Auraliva-Dev-0.5.0-build6](https://github.com/ngbyspy/Auraliva/actions/runs/52134667915) | [59018800](https://github.com/ngbyspy/Auraliva/tree/59018800332445882e692ca4b8581df2d2d50a3b) |
| [Auraliva-Dev-0.5.0-build5](https://github.com/ngbyspy/Auraliva/actions/runs/52131032046) | [a3234b27](https://github.com/ngbyspy/Auraliva/tree/a3234b2756b8012035ee06afe943150884d0aef5) |
| [Auraliva-Dev-0.5.0-build4](https://github.com/ngbyspy/Auraliva/actions/runs/52124753798) | [0ce86cbb](https://github.com/ngbyspy/Auraliva/tree/0ce86cbb11fb4d369ed59f31e0ae9310e52b4c80) |
| [Auraliva-Dev-0.5.0-build3](https://github.com/ngbyspy/Auraliva/actions/runs/52119215550) | [ed1dbf6c](https://github.com/ngbyspy/Auraliva/tree/ed1dbf6c17891f624b3924eb39b26aff757f1716) |
| [Auraliva-0.4.0-build1](https://github.com/ngbyspy/Auraliva/actions/runs/51999305882) | [9dd558e0](https://github.com/ngbyspy/Auraliva/tree/9dd558e0d7523665cf8f988d287e4581c5693565) |

## Minidisc

[Minidisc 26.12.1 体验包](https://github.com/ngbyspy/Auraliva/actions/runs/52082154685) 是独立项目。该次[构建脚本](https://github.com/ngbyspy/Auraliva/blob/2a974cb7a1c947859f907dda55136e32dd73a634/.github/workflows/minidisc.yml)直接检出 [Loriage/Minidisc 的 b5bc777 源码](https://github.com/Loriage/Minidisc/tree/b5bc7773a9e8703db2d1e9fde97ff49f6649bdc5)，使用原项目的 Release Scheme 构建。Minidisc 基于 Cassette，适用 [MPL 2.0](https://github.com/Loriage/Minidisc/blob/b5bc7773a9e8703db2d1e9fde97ff49f6649bdc5/LICENSE)。压缩包随附原项目的 [COPYRIGHT](https://github.com/Loriage/Minidisc/blob/b5bc7773a9e8703db2d1e9fde97ff49f6649bdc5/COPYRIGHT) 和 [NOTICE](https://github.com/Loriage/Minidisc/blob/b5bc7773a9e8703db2d1e9fde97ff49f6649bdc5/NOTICE)。

[SwiftSonic 0.8.2](https://github.com/CassetteLab/swiftsonic/tree/d3e7b5fbee546a39108b48b6ed933dfd4ab41359) 和 [AudioStreaming 26.12.1](https://github.com/Loriage/AudioStreaming/tree/2a0ddae936df36f8cbf45a75404c1bed1c39ac47) 使用 MIT。[依赖声明](licenses/Minidisc-dependencies.txt)另附 AudioStreaming 的 Opus 声明及 [Ogg 和 Vorbis](https://github.com/dimitris-c/AudioXCFrameworks/tree/759c623fcf7bf77cfe9b7153387a8b8fe035db21) 的 BSD 许可。

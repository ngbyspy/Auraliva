# Auraliva 的 FrontAM 播放页

Dev 和模拟器使用 [FrontAM 0.4.10](https://github.com/Fab1e2000/FrontAM/tree/967500f61747bb9fd3527be5b793ec68f91830a2) 的 FrontAMCore 和 FrontAMPlayer。2026-12-27，Auraliva 对这两个模块所做的修改记录在 player.patch 和 Package.swift 中。保留原版权、GPL-3.0 原文、来源清单、FrontAM MIT 正文和第三方声明，随播放器资源包附带。MelismaControls 取自 [MelismaKit 1.2.0](https://github.com/kmgcc/melismakit/tree/789f87a938ec155f43f879278bd81441ac66d8bc)，使用 AGPL-3.0-only。仅供个人使用。

- 保留播放器和必要依赖。原生标签栏、迷你栏、交互式下拉、封面轨迹和音频引擎由 Auraliva 提供。
- 将转场定位视图放入封面实际缩放范围，首次打开时用同尺寸占位区域预先测量。点歌词单独转给本地播放器，保留暂停时点词继续播放。滑动切歌保留方向，使上一首的回零逻辑与按钮一致。
- 隐藏未实现的自动推荐和混音，停用通过 CoreBluetooth 识别耳机型号的调用，保留音频路由显示。
- 云端在临时目录准备固定版本并应用变更。更新时先核对许可、接口、缩放和手势回调，再重新生成补丁。正式版使用基础工程。

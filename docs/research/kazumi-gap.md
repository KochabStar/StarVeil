# StarVeil 与 Kazumi 2.5.0 功能对照

2026-12-16 核对。[Kazumi 2.5.0](https://github.com/Predidit/Kazumi/releases/tag/2.5.0) 发布于 2026-12-13。下文按该标签的官方说明、界面截图和源码，对照 StarVeil 0.1.0+1 当前 Flutter 工程。没有安装 Kazumi 实测，也没有用真实账号或第三方站点衡量成功率。优先级是产品建议。

**2026-12-17 播放流程补充。** StarVeil 已增加联网的[站内播放器](../rules.md#site-player)，由原站页面处理外部脚本、iframe 和手动登录。内存页面继续使用断网解析。站内网页和原生播放器分开记录测试结果。

**本轮收尾。** Windows 已移除系统标题栏，窗口控制并入原有工具栏，原生测试覆盖最大化、还原、缩放边缘和设置页控件。九个站点的指定样本线路已确认网页视频持续推进，真实站点的原生播放仍待扩展和验证。具体样本、未通过站点和后续优先级见[交接文档](../handoff-2026-12-17.md)。

### 参考实现

- [Kazumi 的视频源服务](https://github.com/Predidit/Kazumi/blob/ac7ccfc8e99090777558fad909fd1528da692893/lib/services/video_source/webview_video_source_service.dart)串行处理同一 WebView 上的加载任务，等待视频源事件，支持取消和超时，完成后卸载页面。[Windows 实现](https://github.com/Predidit/Kazumi/blob/ac7ccfc8e99090777558fad909fd1528da692893/lib/webview/video/impl/video_webview_windows_impl.dart)区分 HLS 和其他视频源。
- [Animeko 的网页提取接口](https://github.com/open-ani/animeko/blob/240f7aeb38bfa08f9169212837f10fe464dc1149/app/shared/app-data/src/commonMain/kotlin/domain/media/resolver/WebViewVideoExtractor.kt)将网页加载和资源匹配分离。桌面版使用 CEF，Android 使用系统 WebView。其[数据源代码地图](https://github.com/open-ani/animeko/blob/main/docs/contributing/code/media/media-code-map.md)解释了搜索、选集和视频解析之间的数据流。
- StarVeil 采用可见网页、按来源分区、关闭后释放视图的方式。用户可手动切回原生播放器。12 月 19 日起，唯一且不含账号、查询参数和片段的 HTTPS 媒体候选默认限分集页同源，规则还可声明一个固定 CDN 域名。需原站会话或跨域播放器的内容在站内网页观看。原站播放不会更新原生播放进度。

## 按使用场景对照

| 场景 | StarVeil 已能做什么 | 对照 Kazumi 还差什么 | 建议 |
|---|---|---|---|
| 接入规则 | [表单与 JSON 编辑器](../../lib/rule_editor.dart)、六种模板、文件与批量粘贴、手动分享 `kazumi://`、HTTPS 订阅和仓库、预览、回退、调试与健康检测 | StarVeil 尚未注册系统深链。复杂请求体和原生分集数组仍需填写 JSON | P1 |
| 搜到后能播放 | XPath、CSS、嵌套与分隔字符串 JSON、[GET 与 POST](../../lib/rule_request.dart)、HTTPS 直链、内嵌 JSON、播放接口、[单次授权网页解析](../rules.md#webview)和[站内播放](../rules.md#site-player) | 站内播放兼容性取决于网站和系统浏览器。原生播放器接收的动态媒体范围较小。详见[规则指南](../rules.md) | P0 |
| 发现新番 | 按周放送、动画排名、关键词搜索。榜单与搜索各取首批 20 条 | [热门番组和标签浏览](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/popular/popular_page.dart)、翻页、[题材、放送时间、评分与排名筛选](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/search/search_filter_sheet.dart)、[截图识番](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/search/image_search_page.dart) | P1，识图可后置 |
| 了解一部番、管理追番 | 封面、别名、简介、评分、排名、首播和集数。可收藏、追更、看正片进度 | [角色、制作人员、关联作品、评论和个人评价](https://github.com/Predidit/Kazumi/tree/2.5.0/lib/pages/info)，以及[追番分类和排序](https://github.com/Predidit/Kazumi/tree/2.5.0/lib/pages/collect)。本机尚无完整的想看、在看、看过、搁置、抛弃状态管理 | P1 |
| 换设备续看 | [WebDAV](../../lib/backup_ui.dart) 手动备份、预览合并、撤销。[Bangumi](../../lib/bangumi_sync_ui.dart) 按作品确认导入或写入收藏和已看集 | [WebDAV 自动同步进度、历史和弹幕屏蔽词](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/settings/sync/webdav_sync_page.dart)，以及[追番状态变化时同步 Bangumi](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/settings/sync/bangumi_sync_page.dart)。本机退出后需要重新连接账号 | P1 |
| 优化观看体验 | 换线、试播、倍速、音轨、外挂字幕、全屏、跳片头片尾、连播及 硬件解码开关、[Anime4K 三档](../../lib/enhancement.dart) | [画中画、音量与亮度手势、具体解码器和渲染器选择](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/settings/player_settings.dart)、[计算着色器选项](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/player/super_resolution_dialog.dart)、[视频截图与挑选保存](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/player/player_screenshot_sheet.dart) | P1 |
| 看弹幕 | 规则内弹幕可叠加本地 JSON/XML 或手动匹配的弹弹play 弹幕。有屏蔽词、偏移、位置和透明度设置 | [弹幕来源切换](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/player/danmaku_source_sheet.dart)、[简繁转换、同文合并和正则屏蔽](https://github.com/Predidit/Kazumi/tree/2.5.0/lib/pages/settings/danmaku)。本机匹配和加载仍需用户操作 | P1 |
| 离线观看 | [下载队列](../../lib/downloads.dart)支持直链、部分 HLS 点播、暂停和恢复。重启后未完任务回到暂停 | 缺少 [Android 前台服务保障后台下载](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/services/download/background_download_service.dart)。现有 HLS 仅支持未加密、连续的 MPEG-TS 点播清单 | P1 |
| 投到电视、与朋友看 | 内置播放器在当前设备播放 | [DLNA 投屏](https://github.com/Predidit/Kazumi/blob/2.5.0/README.md)、[外部播放器](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/services/player/external_player.dart)、[SyncPlay 一起看](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/player/syncplay_sheet.dart) | P2 |
| 外观与分发 | Android 和 Windows。已有深浅主题、启动页、海报大小、[个人中心](../../lib/my_page.dart)与[分组设置](../../lib/settings.dart) | [动态配色、OLED 和高刷设置](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/settings/theme_settings_page.dart)、应用在线更新。另缺 macOS、Linux、iOS 客户端。鸿蒙和浏览器版是 Kazumi 分支项目 | P2 |

## 建议的交付顺序

1. **补齐规则兼容性。** [播放接口示例](../../examples/play-api.json)和[两步播放页示例](../../examples/play-page.json)可以在编辑器内试跑。Windows 已用本机样本验证 WebView2 解析和网络限制。仍需在 Android 设备上验证系统 WebView 的运行和释放，并用获授权的样例评估实际兼容率。
2. **降低规则维护成本。** 已支持分字段编辑、试调后另存和分享前风险提示。后续可用获授权的复杂规则核对请求体、分集模板和提示覆盖范围。
3. **缩短追番和续播路径。** 增加分页和筛选、追番分类、可选同步。用两台设备验证同集同剪辑的秒级续播、离线冲突和无痕关闭上报。Bangumi 处理条目与章节，秒级位置交给 WebDAV。

## 已有能力和验证边界

- [Kazumi 功能清单](https://github.com/Predidit/Kazumi/blob/2.5.0/README.md)把番剧更新提醒列为待办。StarVeil 有今日放送和新集的**应用内提醒**，依赖用户加载放送表或刷新来源，尚无系统推送。此前同类调研对此项的说法已校正。
- 保留 StarVeil 的本地目录扫描、集序人工校对、跨剪辑试播保护、按来源重试和备份恢复撤销。换肤时继续保留首次启动不访问 Bangumi、本机搜索不外发的约束。
- [已有验收记录](../m1-acceptance.md)和模拟响应能说明代码路径存在。真实账号、实际站点兼容性、Android 后台和不同设备的解码及超分效果需另行验证。

## 四份本地源码中的超分与设置

| 项目与本地版本 | 核对结果 | 主要位置 |
|---|---|---|
| Kazumi `ac7ccfc8` | 关闭、效率、质量，可选片段或计算着色器。设置分为播放、资源、应用、其他，桌面左栏切换详情 | `lib/pages/settings/{settings_page,player_settings,super_resolution_settings}.dart`、`lib/pages/player/controller/player_super_resolution.dart` |
| AnimeFlow `34a9ea6c` | 轻量、效率、质量和低功耗 FSR 1.0 有各自的着色器组合 | `lib/features/play/infrastructure/player/media_kit/mpv_upscale_shaders.dart` |
| animeko `240f7aeb3` | 性能、质量两档，结合媒体和视口尺寸选择处理方式 | `app/shared/video-player/src/commonMain/kotlin/videoenhancement/VideoEnhancementController.kt` |
| AniCh `c5729a2` | README 列有超分，公开代码标注为 1.0.0。未从该版本确认当前发布版的具体后端与档位 | `README.md` |

StarVeil 采用 Anime4K 的片段着色器。已有的 S 放大模型与从 animeko 的 `utils/video-enhancement-shader-provider/src/commonMain/composeResources/files/shaders/` 补入的五份 Anime4K 模型一起分发，保留[原始 MIT 许可证](../../assets/anime4k/LICENSE)。本机默认关闭，有 S、M、VL 三组修复与放大组合。未接入 FSR 或计算着色器。

[Windows 原生测试](../../integration_test/enhancement_test.dart)以 320×180 样片验证 640×360 的输出，并在同一暂停帧、同一输出尺寸比较原画、仅修复和修复加超分。该验证可以确认本机轻量模型改变了画面，不能说明所有 GPU 的性能或画质改善程度。Android 的 `media_kit_video` 尚不支持 `setSize`，可能只触发修复，需真机验证。

## 界面取舍

依据 Kazumi 的[官方截图](https://github.com/Predidit/Kazumi/tree/2.5.0/static/screenshot)与[导航实现](https://github.com/Predidit/Kazumi/blob/2.5.0/lib/pages/menu/menu.dart)，使用绿色选中态、竖版海报和星期下划线。根据用户提供的个人中心截图及本地 `lib/pages/my/my_space_view.dart`，默认使用深色模式，外观设置可切换浅色。窄屏使用底部导航，宽屏使用左侧导航。StarVeil 使用「首页、搜索、片库、我的」四个入口，保留本地打开和续播动作。首页不自动拉取热门内容，放送表、榜单和在线搜索由用户主动打开。详见[界面规范](../ux.md)。

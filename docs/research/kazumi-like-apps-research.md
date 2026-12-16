# Kazumi 同类软件调研与 StarVeil 功能整合方案

> StarVeil 当前实现与 Kazumi 2.5.0 的逐项比较见[功能差距与界面取舍](kazumi-gap.md)。
>
> 调研时点：2026-12-15 ｜ 调研对象：Kazumi 及开源番剧/二次元聚合客户端
> 范围：以跨平台番剧观看客户端为主。AniCh、Animeko 与 AnimeFlow 的补充核对依据项目仓库、文档和版本说明，未进行安装实测。
> 影视方向见[影视调研](video-tv-apps-research.md)。两份调研合并后的模块边界、技术选型与实施顺序见 [StarVeil 统一架构设计](../architecture.md)。下文第 5、6 节保留为原始提案。

---

## 1. 结论先行

1. **Kazumi 的核心竞争力不是“源”，而是“低门槛规则 + 多平台 + 开箱即用的观看体验”**：5 行 XPath / API 规则即可接入站点，配合多源弹幕、Anime4K 超分、投屏、一起看、WebDAV/Bangumi 同步、规则仓库与镜像分发。
2. **Animeko 把追番、自动选源与手动纠错串在一起**。支持 Bangumi 进度、在线与 BT、Jellyfin / Emby、自定义源与订阅。自动匹配不准时可直接浏览来源剧集，手选后能沿用该来源。
3. **Miru / EasyBangumi（纯纯看番）/ Aniyomi 证明了“脚本插件 + 插件仓库 + 追踪 + 本地库”的扩展性**，但也暴露了共同短板：Android 单端、插件安装/调试体验差、同步能力缺失、旧 JS 引擎能力受限。
4. **AniBaka（2026 新秀）把“规则管线标准化 + 超分/补帧堆料”推到新高度**：`anx-rule/2` 的 search/detail/play 三段管线、宿主能力注入（HTTP/DOM/WebView/Cookie）、AnimeJaNai/RIFE 桌面级增强，是 StarVeil 规则层的重点参考。
5. **StarVeil 的机会点 = 规则/脚本双引擎（易写 + 能打）+ 元数据/同步优先（local-first）+ 跨平台一致的播放与增强体验**，而不是再造一个“源聚合壳”。

---

**补充结论**　[第 2.2 节](#animeko)核对 Animeko 的自定义源和集序管理，[第 2.7 节](#anich)补充 AniCh 的纠错与历史检索，[第 2.8 节](#animeflow)补充 AnimeFlow 的播放反馈与下载路径。结合三款软件，优先解决找错集、播放中断和找不回进度三个问题。

## 2. 竞品全景

### 2.1 Kazumi（Predidit/Kazumi）
- **定位**：基于自定义规则的跨平台番剧采集与在线观看 App，应用本身不内置任何番源。
- **技术栈**：Flutter（Dart），GPL-3.0，~46k Star。
- **平台**：Android 10+ / Windows 10+ / macOS 10.15+ / Linux（实验） / iOS 13+（侧载） / HarmonyOS 5+（分支，侧载） / F-Droid。
- **亮点**：
  - 规则：XPath（最多五行）或 API 规则，分别负责搜索与选集；支持规则仓库（KazumiRules，含镜像）、剪贴板/JSON/文件导入、`kazumi://` 链接分享、自建规则模板。
  - 观看：番剧搜索、目录、时间表、分集、多视频源切换、倍速、字幕、硬件加速、外部播放器。
  - 弹幕：接入弹弹play，多源弹幕，简繁转换，屏蔽词同步。
  - 增强：Anime4K 实时超分辨率、截图连拍挑选。
  - 追番与同步包括追番列表、历史、WebDAV 和 Bangumi 同步。2.5.0 官方清单仍将更新提醒列为待办。
  - 社交与投放：DLNA 投屏、一起看（SyncPlay）。
- **不足**：规则只覆盖“搜索 + 选集”，复杂站点（JS 渲染、加密参数、播放器协议）适配能力有限；规则质量依赖社区；BT/本地片库缺失；UI 相对朴素。

<a id="animeko"></a>

### 2.2 Animeko（open-ani/animeko，原 Ani）
- **定位**：一站式找番、追番、看番的弹幕追番平台。
- **技术栈**：100% Kotlin / Compose Multiplatform，AGPL-3.0，~22.5k Star。
- **平台**：Android / Windows / macOS / Linux / iOS（自签）。
- **亮点**：
  - 元数据：Bangumi 番剧信息、社区评价、追番进度与收藏云同步（也可游客体验）。
  - 片源：在线源 + BitTorrent（内置 BT 引擎、自动做种、边下边播）+ Jellyfin/Emby，自动整合多源并兼顾画质与缓冲。
  - 弹幕：弹弹play、其他弹幕站、Animeko 公益弹幕服务器的多源聚合；弹幕云过滤（AI 规划中），支持发送弹幕并绑定 Bangumi 账号防滥用。
  - 离线缓存覆盖所有数据源类型；针对 BT 做边下边播优化。
- **配置能力**　[官方文档](https://animeko.org/wiki/)明确列出自定义数据源编辑器与自动选源器。[版本记录](https://github.com/open-ani/animeko/releases)还说明可分组管理订阅和自定义源，订阅内来源更名时保留启用状态。此前关于新增来源主要依赖官方修改代码的判断有误。
- **选源与集序**　[官方更新日志](https://animeko.org/changelogs/)记载 6.3.0 支持手动浏览来源剧集并记住选择，正片与特别篇分组，切集和连播限定在同类中。6.4.0 增加 JSON API 数据源，支持按弹幕来源单独预览文字转换。
- **借鉴边界**　记住选用的来源可以减少重复操作。下一集仍需独立确认映射，不能把第 3 集的线路序号直接套到第 4 集。数据源编辑能力也不足以证明可运行任意第三方脚本。

### 2.3 Miru（miru-project/miru-app）
- **定位**：支持视频/漫画/小说扩展源的多功能媒体应用。
- **技术栈**：Flutter + QuickJS 扩展引擎，AGPL-3.0，~5.8k Star。
- **平台**：Android / Windows / Web。
- **亮点**：
  - JS 扩展源：元数据注释式声明（name/version/package/type/webSite 等），支持自定义扩展仓库与代理、官方扩展仓库开箱可用、调试日志友好。
  - 元数据：TMDB 多语言信息；统一系统 UI 语言（Material/Fluent 自适应）。
  - 进度记忆、BT 种子播放。
- **不足**：数据同步长期在 TODO；漫画/小说/视频统一模型导致单项深度不足；Web 端能力受限；播放器与增强能力弱于 Kazumi/Animeko。

### 2.4 Aniyomi（aniyomiorg/aniyomi，Tachiyomi/Mihon 系）
- **定位**：Android 全功能动画播放 + 漫画阅读库。
- **技术栈**：Kotlin，Apache-2.0（仓库已归档/由社区续作），Android 8.0+。
- **亮点**：
  - 插件：APK 形式扩展，生态成熟；本地源（本地动漫/漫画刮削）。
  - 库管理：分类、更新、下载、计划备份、可配置阅读器与 mpv 播放器。
  - 追踪：MyAnimeList / AniList / MangaUpdates / Shikimori / Bangumi / Kitsu；按观看百分比自动标记进度。
- **不足**：Android 单端；APK 插件安装门槛与安全风险；规则编写门槛高（Kotlin 扩展）；无超分/投屏等体验增强。

### 2.5 EasyBangumi（纯纯看番）
- **定位**：Android 看番应用，支持多番剧源与插件化。
- **技术栈**：Kotlin / Jetpack Compose，GPL-3.0，~4.1k Star。
- **亮点**：
  - 番源导入：JS 仓库（index.jsonl）与社区 APK 仓库；插件市场。
  - 功能：搜索、推荐、收藏追番、分类、多主题、倍速、历史、DLNA 投屏、下载、弹幕。
  - 数据：Bangumi 收藏/进度同步；本地源自动刮削；智能下载自动处理番剧信息与编码。
- **不足**：Android 单端；Rhino JS 引擎老旧（不支持 let、async 等）；插件安装引导体验差（社区反馈）；仓库/插件生态分散。

### 2.6 AniBaka（AniBakaBaka/AniBaka，2026）
- **定位**：跨平台番剧聚合、媒体播放与弹幕客户端，强调“通用媒体客户端 + 规则执行环境”。
- **技术栈**：Flutter（Dart），GPL-3.0，~0.8k Star。
- **平台**：Android / Windows / macOS / Linux / iOS。
- **亮点**：
  - 规则：`anx-rule/2` JSON 管线（search → detail → play），由统一解释器执行；HTTP/DOM/WebView/Cookie/播放器能力由宿主注入，规则只描述差异。
  - 体验：弹幕、字幕、离线缓存、投屏、本地媒体库、本地字体导入、内置播放源。
  - 增强（Windows）：AnimeJaNai 实时超分（TensorRT/DirectML 自动选择，质量/均衡/性能三档，可叠加 Anime4K/DLSS）、RIFE 补帧 2×/3×/4×、细节/亮度/对比度/饱和度/伽马调节、原画/超分同帧对比。
- **不足**：项目新、规则生态小；增强能力偏 Windows 桌面；移动端深度待验证。

<a id="anich"></a>

### 2.7 AniCh（Sle2p/AniCh）

- **定位与证据**　[仓库 README](https://github.com/Sle2p/AniCh/blob/c5729a28/README.md)列出多来源、超分辨率、番剧索引、离线缓存、弹幕过滤和举报等功能，并注明公开源码对应 1.0.0。后续发布功能按发布说明核对，不能从旧源码推断当前实现或复用许可。
- **看错集时能纠正**　[1.5.29](https://github.com/Sle2p/AniCh/releases/tag/1.5.29)新增未识别剧集展示、番剧纠错、观看记录搜索，以及云端、本地、画廊等历史视图。用户有机会找回被自动匹配遗漏的内容。
- **观看时减少跳转**　[1.5.21](https://github.com/Sle2p/AniCh/releases/tag/1.5.21)增加播放页追番入口。[1.5.17](https://github.com/Sle2p/AniCh/releases/tag/1.5.17)增加一起看、缩放拖动、色觉辅助滤镜与鸿蒙适配。
- **StarVeil 取舍**　首版在历史中提供本机检索，在详情单列待核对项，纠错可撤销。云端历史等同步能力落地后再分视图，避免空入口。

<a id="animeflow"></a>

### 2.8 AnimeFlow（openAnimeFlow/AnimeFlow）

- **定位与证据**　[项目仓库](https://github.com/openAnimeFlow/AnimeFlow)列出五端支持、多数据源、自定义爬虫配置、Bangumi 收藏同步、弹弹Play 与 Anime4K。
- **播放失败时留在视频区域**　[版本记录](https://github.com/openAnimeFlow/AnimeFlow/releases)中的 2.7.1 增加播放器状态信息，解析失败或播放错误直接在播放器内展示。用户仍看得到正在处理的作品和集号。
- **下载与播放分开**　同一发布记录说明，详情页剧集弹窗和播放页剧集区域都能进入下载页，无需等待当前播放解析完成才显示菜单。StarVeil 可让两个入口共用同一下载任务，只有任务执行时才检查资源是否可用。
- **弹幕避让有设备限制**　[2.8.0](https://github.com/openAnimeFlow/AnimeFlow/releases/tag/v2.8.0)加入基于人物识别的弹幕避让，明确不支持 MDK 内核。StarVeil 优先提供手动显示区域和密度控制，人物识别推迟到性能与兼容性验证之后。

### 2.9 Animius 及其他
- **Animius**：Jetpack Compose 简洁 Android 番剧 App，弹幕、多源、下载（Sakura 系），定位轻量单端。
- **Anikumo**：动漫/漫画/小说/影视四合一、规则驱动、内置弹幕、WebDAV/GitHub 同步，思路值得借鉴但体量与成熟度小。
- **基础设施**：弹弹play（弹幕开放平台/匹配）、Bangumi（元数据/收藏/进度）、TMDB / AniList（影视/动画元数据）。

---

## 3. 功能矩阵（截至 2026-12）

补充核对的三款产品以第 2 节所列版本为准。“待核实”表示现有公开材料不足以判断。目标列保留早期设想，实施阶段以[统一架构](../architecture.md)为准。

| 能力 | Kazumi | Animeko | Miru | Aniyomi | EasyBangumi | AniCh | AnimeFlow | AniBaka | StarVeil 目标 |
|---|---|---|---|---|---|---|---|---|---|
| 平台 | 全平台 | 全平台(含 iOS 自签) | Android/Win/Web | Android | Android | 多端，含 Android、鸿蒙 | Android / iOS / Windows / macOS / Linux | 全平台 | 全平台 |
| 源接入 | XPath/API 规则 | 在线、BT、Jellyfin/Emby、自定义源与 JSON API | JS 扩展 + 仓库 | APK 扩展 | JS/APK 插件 | 多番剧源 | 多源、自定义爬虫配置 | JSON 规则管线 | **声明式规则 + 沙箱脚本双引擎** |
| 规则/插件仓库 | ✅ 含镜像/深链 | 支持订阅与自定义分组 | ✅ 自定义仓库+代理 | ✅ 扩展仓库 | ✅ JS/APK 仓库 | 待核实 | 待核实 | ✅ 规则仓库 | ✅ 带 CI 校验/评分/签名/镜像 |
| 元数据 | Bangumi 同步 | **Bangumi 深度整合** | TMDB | 多追踪器 | Bangumi | 番剧索引、未识别剧集与纠错 | Bangumi 收藏与条目信息 | 基础 | **Bangumi 为主 + TMDB/AniList 映射** |
| 弹幕 | 多源(弹弹play)/简繁/屏蔽同步 | 聚合弹幕与自建服务，AI 云过滤仍在推进 | ❌ | 基础 | 有 | 过滤、举报、分集评论 | 弹弹Play、人物避让（部分内核） | 多源 | **聚合 + 云过滤 + 屏蔽词同步 + 自建可选** |
| 超分/补帧 | Anime4K | ❌ | ❌ | ❌ | ❌ | 超分辨率 | Anime4K | **Anime4K+AnimeJaNai+RIFE** | Anime4K 全端，桌面可选 AI 超分/补帧 |
| BT/边下边播 | ❌ | **✅ 自动做种** | 种子播放 | 部分 | ❌ | 待核实 | 待核实 | ❌ | P2 引入 BT 引擎 |
| 离线缓存 | ✅ 下载 | ✅ 全源缓存 | 基础 | ✅ | ✅ 智能下载 | 离线缓存 | 详情与播放页均可发起下载 | ✅ | ✅ 断点续传 + 离线弹幕 |
| 投屏/一起看 | ✅ DLNA + SyncPlay | ❌ | ❌ | ❌ | DLNA | 一起看 | 待核实 | 投屏 | ✅ DLNA + SyncPlay |
| 本地媒体库 | ❌ | Jellyfin/Emby | ❌ | ✅ 本地源 | ✅ 本地源刮削 | 本地记录视图，媒体库待核实 | 可选本地视频，媒体库待核实 | ✅ | ✅ 本地/Emby/Jellyfin |
| 数据同步 | WebDAV + Bangumi | Bangumi | ❌ TODO | 计划备份 | Bangumi | 区分云端与本地历史 | Bangumi 收藏同步 | WebDAV/GitHub | **local-first + WebDAV + Bangumi + 自建 E2EE** |
| 依赖协议 | GPL-3.0 | AGPL-3.0 | AGPL-3.0 | Apache-2.0 | GPL-3.0 | 许可待核实 | AGPL-3.0 | GPL-3.0 | 待定（见 §6） |

---

## 4. 各软件“最值得整合的优点”

| 来源 | 整合点 | 在 StarVeil 的落点 |
|---|---|---|
| Kazumi | 5 行 XPath/API 规则的极低门槛；规则仓库 + 镜像 + `kazumi://` 深链；Anime4K 分档；DLNA + 一起看；截图连拍；弹幕简繁转换与屏蔽词同步 | 规则 DSL 的“简单档”；规则市场；播放器增强预设；社交观看 |
| AniCh | 未识别剧集、纠错、观看记录搜索 | 详情页保留待核对项，片库可检索本机历史 |
| Animeko | 手动查找并记住来源、同类型切集、自定义源与订阅 | 按季记忆偏好，逐集复核可用性，正片与特别篇分开导航 |
| AnimeFlow | 播放器内报错、独立下载入口、弹幕人物避让 | 在原位置提供恢复操作，下载任务统一管理，人物避让按能力启用 |
| Miru | QuickJS 沙箱扩展、声明式元数据、调试日志；自定义扩展仓库与代理；TMDB 多语言元数据；系统 UI 自适应 | 脚本扩展运行时；仓库代理/镜像；元数据 Provider 抽象 |
| Aniyomi | 成熟的扩展生态治理；多追踪器（MAL/AniList/Bangumi/Kitsu/Shikimori）；本地源刮削；分类库/计划备份；mpv 播放器 | 追踪器适配层；本地库；备份策略；播放器内核选型 |
| EasyBangumi | JS 仓库（jsonl 索引）+插件市场；智能下载处理编码/信息；本地源自动刮削；轻量主题系统 | 规则仓库索引格式参考；下载命名与转码策略；本地 NFO 刮削 |
| AniBaka | search/detail/play 三段式标准管线；宿主能力注入（HTTP/DOM/WebView/Cookie/播放器）；AnimeJaNai/RIFE 及画质调节/同帧对比；规则仓库 | 规则 DSL 的“标准档”；WebView 兜底解析；桌面增强模块 |

---

## 5. StarVeil 产品与技术方案（整合版）

### 5.1 产品定位
**StarVeil = 规则驱动的跨平台二次元观看客户端**：
- 对用户：装完即用（引导选仓库 → 一条规则即可搜番），观看链路顺滑（秒开、弹幕、超分、投屏、续播、离线）。
- 对规则作者：能写“5 行 XPath”，也能写“完整管线”，还能用 JS 处理复杂站点；有调试工具与本地回放。
- 对生态：规则/扩展仓库有 Schema 校验、CI 试跑、评分举报、签名与镜像。
- 对多端：Android / Windows / macOS / Linux 优先，iOS / HarmonyOS 次之；数据 local-first，不绑账号。

### 5.2 技术选型建议
| 维度 | 建议 | 理由 |
|---|---|---|
| 客户端框架 | **Flutter + media_kit(libmpv)** | Kazumi/AniBaka 验证了全平台与超分 shader 路线；media_kit 支持桌面/移动、libass 字幕、Anime4K shader；iOS/HarmonyOS 可延展 |
| 备选 | Compose Multiplatform（Animeko 路线） | 若团队 Kotlin 强、重桌面/Android 可选；但 iOS 与 HarmonyOS 成本更高、桌面增强生态弱 |
| 规则运行时 | Dart 原生解释器 + QuickJS（或 WASM）脚本沙箱 | 简单规则零开销；复杂站点脚本化；沙箱限制网络/文件权限，超时/内存隔离 |
| 解析兜底 | WebView（移动/桌面 WebView2） | 处理 JS 渲染、Cloudflare/验证码跳转；结果回传宿主 |
| 数据库 | SQLite（Drift）+ 本地文件缓存 | local-first；规则、番剧、历史、弹幕缓存统一 |
| 播放 | libmpv + 自定义 overlay（弹幕） + shader 管线 | 硬件解码、Anime4K、字幕、HLS/DASH、直播流 |
| BT（P2） | libtorrent 绑定 | 与 Animeko 同等能力：做种、限速、边下边播 |
| 同步 | WebDAV 为主 + Bangumi OAuth + 可选自建服务（E2EE） | 覆盖无账号/有账号/自建三类用户 |

### 5.3 分层架构
```
apps/starveil_app                # Flutter UI：首页/搜索/详情/播放/追番/规则/设置
packages/
  core_domain                    # 统一模型：Series/Episode/MediaSource/Rule/Danmaku/History
  source_engine                  # 规则解析器(XPath/CSS/JSONPath/Regex/API) + 脚本沙箱 + WebView 宿主
  source_registry                # 仓库索引、深链导入、版本/签名、健康检查、限流与 Cookie 隔离
  metadata                       # Bangumi / TMDB / AniList Provider + ID 映射 + 本地 NFO 刮削
  playback                       # libmpv 封装、选源器、预加载、硬解、shader(Anime4K/AI)
  danmaku                        # 聚合匹配、时间轴、简繁、过滤引擎、渲染 overlay、发送
  sync                           # local-first、WebDAV、Bangumi、合并策略、E2EE
  download                       # HTTP 分片/断点续传、BT、编码策略、离线弹幕
  rules/                         # JSON Schema + 示例规则 + CI dry-run 测试用例
```

### 5.4 规则/脚本双引擎（最重要差异化）
1. **L1 声明式规则（对标 Kazumi）**
   - JSON/YAML 声明，搜索与选集/播放两段式；支持 XPath/CSS/JSONPath/正则与变量模板。
   - 目标是“5 行能写完”，规则作者可只填 search + chapter。
2. **L2 标准管线（对标 AniBaka `anx-rule/2`）**
   - 统一 `search → detail → play` 三段输出；HTTP/DOM/WebView/Cookie/播放器能力由宿主注入，规则只描述站点差异。
   - 支持多线路、字幕轨、请求头/Cookie/Referer 传递、播放器协议标记（mp4/hls/dash/flv）。
3. **L3 脚本扩展（对标 Miru/EasyBangumi，但升级运行时）**
   - QuickJS/WASM 沙箱（避开 Rhino 老引擎问题），JS 支持现代语法与异步；提供类型提示与调试日志。
   - 权限清单（网络域名白名单、是否允许 WebView、是否读写 Cookie），超时与内存上限；执行日志可回放。
4. **宿主内置能力**
   - 统一 HTTP 客户端（代理、重试、缓存、UA/Referer 管理、Cookie Jar 按源隔离）、并发限流、字符集/压缩处理。
   - WebView 解析凭据抓取（token/cookie/最终地址），支持手动过验证。
   - 规则调试器：单步执行、选择器高亮、请求回放、返回预览、断点 mock。

### 5.5 源注册中心与治理
- 仓库索引 `index.jsonl`（借鉴 EasyBangumi/KazumiRules），字段含 id/name/version/minAppVersion/type/author/tags/checksum/signature。
- CI：Schema 校验 → 规则干跑（用固定 HTML/JSON fixture 验证 search/detail/play）→ 变更 diff → 自动发布；阻止坏规则入仓。
- 客户端：多仓库 + 镜像切换、代理、深链导入、剪贴板/文件导入、版本升级与回滚、签名校验。
- 源健康：延迟、成功率、解析失败原因分类、最近可用时间；自动降级并提示“换源”；失败率过高自动禁用并上报。
- 用户侧：源评分/举报/隐藏、按内容类型过滤。

### 5.6 元数据、选源与播放
- 元数据 Provider：**Bangumi 为中文社区主源**（番剧信息、章节、评价、收藏/进度同步），TMDB/AniList 提供多语言与补全；统一 `Series` 模型并做 ID 映射；本地源支持 NFO/文件名刮削。
- 统一 `MediaSource`：在线流（mp4/hls/dash/flv）、BT、WebDAV、Jellyfin/Emby、本地文件；选源评分 = 分辨率/码率/编码兼容性 + 首帧延迟 + 历史成功率 + 字幕可得性；失败自动切换下一候选并记忆偏好。
- 播放：手势、倍速、字幕（内嵌/外挂/搜索下载 P2）、跳过片头片尾、截图连拍、外部播放器、DLNA、SyncPlay 一起看。
- 离线：分片下载、断点续传、并发限速、HEVC/AV1 兼容策略（可选转封装/转码提示）、下载完成写入媒体库、离线弹幕打包。
- BT（P2）：libtorrent 自动做种可开关、磁盘/内存/上传限速、顺序下载边下边播、种子健康度排序。

### 5.7 弹幕系统
- 聚合：弹弹play 开放平台 + 其他来源 + 可选自建公益弹幕服务；按标题/集数/第三方 ID（Bangumi/TMDB/IMDb）多键匹配，支持手动改绑与偏移校准。
- 处理：去重合并、时间轴线性偏移、简繁转换、屏蔽词/正则/用户屏蔽、云黑名单同步、可选 AI/规则云过滤、密度限制与防刷。
- 发送（P2）：绑定账号、频率限制、举报入口。
- 渲染：滚动/顶部/底部、透明度/描边/字号/速度/同屏密度、性能自适应丢帧；overlay 与 libmpv 时间轴对齐。

### 5.8 数据与同步（local-first）
- 本地 SQLite 为唯一真相，操作写 WAL/变更日志；同步采用变更集合并 + 冲突按时间/设备策略处理，保证离线可用。
- 同步通道：WebDAV（通用备份包/增量）、Bangumi OAuth（收藏与进度双向）、可选自建同步服务（端到端加密，服务端只存密文）。
- 同步内容：追番收藏、观看进度与历史、规则订阅与偏好、屏蔽词、播放设置；敏感项（Cookie/token）默认不上云。
- 多端续播：播放中定时上报进度，冲突取“更靠后且非终点”策略，完成态优先。

### 5.9 播放增强
- 全端：Anime4K 三档（效率/均衡/质量）+ 硬件解码切换 + 功耗/温度策略（移动端低电量自动关闭）；着色器预设导入。
- 桌面高配（P2/P3）：AnimeJaNai/TensorRT/DirectML 可选（与 Anime4K 叠加）、RIFE 2×/3×/4× 补帧、细节/亮度/对比度/饱和度/伽马调节、原画/超分同帧对比；一键开关与 GPU 能力探测。

### 5.10 UI/UX 与合规
- 首次启动：免责声明 → 规则仓库/镜像选择 → 至少装一条规则 → 引导搜番；空状态给出明确指引（Kazumi/EasyBangumi 的痛点经验）。
- 自适应：Material 3（Android）/ Fluent 风格（Windows/macOS 贴近系统）/ 多主题 + 跟随系统暗黑 + 自定义字体。
- 免责声明：不内置任何内容源、不托管/不存储视频、规则由第三方提供；仓库提供举报与下架机制。
- License 提醒：Kazumi(GPL-3.0)、EasyBangumi(GPL-3.0)、AniBaka(GPL-3.0)、Animeko/Miru(AGPL-3.0)、Aniyomi(Apache-2.0)。**若直接复用上述代码，StarVeil 需选择兼容的开源协议（倾向 AGPL-3.0，或对外开源）；若只借鉴产品思路/接口设计，可自主定协议，但需注意规则格式与社区规则文件的版权/许可。**

---

## 6. 分阶段路线图

| 阶段 | 目标 | 内容 | 验收 |
|---|---|---|---|
| P0 MVP（4-6 周） | 能搜、能看、有弹幕 | Flutter 壳；L1 规则引擎（search/detail/play，XPath/CSS/JSONPath/API）；规则仓库导入/深链；源健康与换源；libmpv 播放器；Dandanplay 弹幕；追番/历史；WebDAV 备份；Android + Windows/macOS | 5 条以上规则跑通；首帧 < 2s；续播准确 |
| P1（4-6 周） | 体验完整、生态起步 | 标准管线 L2；JS 沙箱扩展 L3；弹幕聚合/简繁/屏蔽词同步/过滤；Bangumi 同步；时间表/更新提醒；下载（断点续传+离线弹幕）；DLNA；Anime4K 三档；规则 CI + 镜像 + 调试器；本地源刮削 | 规则仓库 CI 坏规则拦截率 100%；崩溃率 < 0.5% |
| P2（6-8 周） | 接近 Animeko 的片源与增强 | BT 引擎（做种/限速/边下边播）；Jellyfin/Emby/WebDAV 源；桌面 AI 超分/补帧；SyncPlay 一起看；弹幕发送与云过滤；自建 E2EE 同步；iOS/HarmonyOS 构建 | BT 边下边播首帧 < 5s；多端同步合并无丢失 |
| P3 | 社区与多品类 | 规则市场（评分/举报/订阅）、漫画/小说模型扩展、TV 端适配、插件权限审计 | 规则作者周留存、源可用率 ≥ 95% |

---

## 7. 关键风险与对策

| 风险 | 对策 |
|---|---|
| 版权与下架风险 | 应用不内置源；免责声明与举报机制；不缓存/不转发视频；弹幕服务内容治理 |
| 规则失效快、维护成本高 | 标准管线 + 调试器 + CI 干跑 + 源健康自动降级 + 社区仓库激励 |
| 脚本扩展安全 | QuickJS/WASM 沙箱、域名白名单、权限声明、静态扫描、仓库签名、超时/内存限制 |
| 超分/AI 补帧性能与兼容 | GPU 探测分级、默认关闭、低电量关闭、桌面可选后端（TensorRT/DirectML）、可回退原画 |
| BT 合规与资源占用 | 默认关闭、用户显式开启、做种开关与限速、磁盘配额；不做种时仅下载 |
| AGPL/GPL 传染 | 立项即确定协议；不复制代码只借鉴设计；引用库单独审查许可 |
| 多端一致性与体积 | 共享 Dart 业务层；平台特性插件化；按平台裁剪增强模块 |

---

## 8. 参考来源

- AniCh [项目仓库](https://github.com/Sle2p/AniCh) · [版本记录](https://github.com/Sle2p/AniCh/releases)
- AnimeFlow [项目仓库](https://github.com/openAnimeFlow/AnimeFlow) · [版本记录](https://github.com/openAnimeFlow/AnimeFlow/releases)
- Animeko [数据源文档](https://animeko.org/wiki/) · [更新日志](https://animeko.org/changelogs/)

- Kazumi GitHub / 官网 / 文档：https://github.com/Predidit/Kazumi ｜ https://kazumi.app/ ｜ https://kazumi.app/docs/rules/introduce-rules/
- KazumiRules：https://github.com/Predidit/KazumiRules
- Animeko GitHub / 官网 / FAQ：https://github.com/open-ani/animeko ｜ https://animeko.org/ ｜ https://animeko.org/wiki/faq/
- Miru GitHub / 文档：https://github.com/miru-project/miru-app ｜ https://miru.js.org/
- Aniyomi GitHub / 文档：https://github.com/aniyomiorg/aniyomi ｜ https://aniyomi.org/docs/
- EasyBangumi GitHub / 官网：https://github.com/easybangumiorg/EasyBangumi ｜ https://easybangumi.org/
- AniBaka GitHub / 文档：https://github.com/AniBakaBaka/AniBaka ｜ https://docs.anibaka.com/guide/what-is-anibaka
- Animius：https://github.com/lanlinju/Animius
- ACGN 软件汇总：https://github.com/oldsento/ACGN-software-collection

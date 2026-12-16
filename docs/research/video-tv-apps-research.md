# 影视类（电影/电视剧/综艺/直播）同类软件调研与 StarVeil 整合方案

> 调研时点：2026-12-15 ｜ 关联文档：[番剧调研](kazumi-like-apps-research.md)
> 两份调研合并后的模块边界、技术选型与实施顺序见 [StarVeil 统一架构设计](../architecture.md)。下文第 5、6 节保留为原始提案。
> 说明：本文覆盖“点播聚合 + 直播 + 媒体库 + 网盘 + 弹幕/字幕”整条影视链路，并给出 StarVeil 影视模块的整合设计。

---

## 1. 结论先行

1. **影视领域没有“单一 Kazumi”，而是四条路线各自称王**：
   - **TVBox 系（Android/TV 壳）**：配置接口（单仓/多仓）+ 苹果 CMS 采集站 + 爬虫 Spider + M3U/EPG 直播，生态最大、直播最强，但仅 Android TV、源质量参差、jar 爬虫有安全风险。
   - **Web 自托管聚合（MoonTV / LibreTV / KatelyaTV）**：Next.js + ArtPlayer/hls.js，聚合搜索、追更、榜单、管理后台、Docker/Vercel 部署，跨端靠浏览器，但没有原生客户端/离线/直播深度（MoonTVPlus 在补）。
   - **Stremio + Addon（Torrentio 等）**：开放的 addon 协议（catalog/meta/stream/subtitles），元数据与片源解耦，跨全平台，BT/网盘/Debrid 都走插件；但依赖社区 addon，中文源与直播弱。
   - **媒体库/播放器（Jellyfin/Emby/Plex + Infuse/VidHub + 弹弹play）**：刮削、转码、多用户、杜比/字幕/网盘直连体验最好，弹弹play 的“本地文件自动识别 + 在线弹幕 + AI 字幕 + BT + 远程访问”是观看体验标杆。
2. **中文影视源的事实标准是“苹果 CMS 采集站 API”**：TVBox 站点、MoonTV/LibreTV 点播源、大量社区接口都围绕 `/api.php/provide/vod/`（`ac=list`/`ac=videolist`、`wd`、`pg`）；谁做好 CMS API 兼容 + 多仓订阅 + 源健康，谁就接住了最大生态。
3. **直播是影视场景的刚需差异化**：M3U/TXT/JSON 源 + XMLTV/DIYP EPG + 台标/频道清洗/线路切换/回看，FongMi/TV 与 TVBox 多仓是参考标准；MoonTV 系已开始补直播+超分+Timeline 节目单。
4. **StarVeil 的机会**：把番剧侧已规划的“规则/插件 + 元数据 + 播放增强 + 弹幕 + local-first 同步”复用到影视，再补上 **TVBox 配置兼容层、Apple CMS 适配器、M3U/EPG 直播、TMDB/豆瓣榜单、可选自托管服务端**，做成“**原生全平台 + 空壳可配置 + 可选自托管**”的影视聚合客户端。

---

## 2. 竞品全景

### 2.1 TVBox 系（点播壳 + 爬虫 + 直播）
- **源流**：TVBox 最早由 `CatVodTVOfficial/TVBoxOSC` 开源（原仓库已删），爬虫接口沿用猫影视（CatVod）Spider 规范；应用本身不含片源，用户填入**配置接口**（JSON 地址）后按配置里的站点（苹果 CMS 采集站或爬虫 Spider）获取点播，按直播源（M3U/TXT/JSON）播放电视直播。
- **代表分支/衍生**：
  - **FongMi/TV（OK影视/蜂蜜影视）**：~11k Star，GPL-3.0，Android TV/手机/平板；本地文件与网址播放；分类筛选、跨站搜索、收藏、播放记录、无痕模式；倍速、字幕、弹幕、片段跳过、画中画、后台音频；直播分组选台、节目单、频道收藏、线路切换；遥控器/手势/DLNA 投放与接收；网页遥控、文件传输、记录同步、Android Auto；爬虫开发文档覆盖 Java/Python/QuickJS（CatVodSpider）。社区还有“OK影视Pro 带弹幕”版本。
  - **影视仓**：基于 TVBox 源码修改，知名度高；TV 版/游戏版/短视频版；支持**多仓**、换源、功能优化；配置方式与 TVBox 基本一致。
  - **其他**：takagen99/Box、q215613905/TVBoxOS、WebHomeTV、天光云影等大量空壳。
- **配置模型**：
  - 单仓：一份 JSON 配置（sites/parses/lives/flags 等）；多仓：外层是 `urls` 清单（配置目录），先选仓再加载单仓，解决“换接口=换地址”的痛点。
  - 站点类型覆盖 XML/JSON 采集接口、Spider 爬虫（jar/csp）、远程源等；直播配置支持传统文本、M3U、JSON，`lives` 可含 EPG/台标/UA/Referer/header/catchup/时区等；解析 parses 处理播放地址嗅探。
- **规则生态**：CatVod Spider（Java/JS/Python）、**drpy** JS 规则引擎、T4 服务端源；社区“饭太硬/肥猫/王二小/菜妮丝”等仓库接口大量分发。
- **优点**：生态最大、TV 端体验成熟、直播/EPG/多仓/换源/遥控器/网页遥控齐全、配置格式开放。
- **不足**：Android 单端（iOS/桌面/Web 缺失）；jar 爬虫可执行任意代码、安全风险高；源质量与广告不可控；无统一元数据/刮削/弹幕体系；界面与交互偏 TV 工具化。
- **协议**：FongMi/TV 为 GPL-3.0（分支各自协议，TVBox 原版已删源）。

### 2.2 Web 自托管影视聚合（MoonTV / LibreTV / KatelyaTV）
- **MoonTV（MoonTechLab/LunaTV 系）**：
  - Next.js 14 + Tailwind + TypeScript，MIT；Docker/Vercel 一键部署，`PASSWORD` 环境变量访问保护。
  - 功能：多源聚合搜索、详情页（剧集/演员/年份/简介）、HLS.js + ArtPlayer 在线播放、M3U8 多线程下载、收藏 + 继续观看（Redis/Upstash 同步进度）、**剧集追更**（总集数/未看集数/今日新更）、**弹幕**（依赖 danmu_api 后端）、**新番日历**（Bangumi API）、豆瓣榜单/短评、视频源脚本（实验性）、管理后台配置 `api_site`（苹果 CMS 源）/`custom_category`/`cache_time`。
  - 新版本为空壳：无内置播放源，需自行收集；管理后台/配置文件/环境变量合并配置。
  - 衍生：MoonTVPlus 增加直播页（超分、EPG Timeline、外部播放器、FLV 直播、地址解析）、更多源与脚本；KatelyaTV（~2.9k Star，MIT）为 MoonTV(LunaTV) 二次开发，延续自托管/聚合搜索/管理后台能力，作者后续项目 DecoTV；Stardm0/MoonTV 等自行维护分支。
- **LibreTV（LibreSpark/LibreTV）**：
  - ~27.7k Star，AGPL-3.0；Next.js 15（App Router）+ TypeScript + Tailwind；播放内核 ArtPlayer + hls.js；亮暗主题。
  - **空壳设计**：不内置任何采集站与频道源；点播源=苹果 CMS 采集站 API（`/api.php/provide/vod`），直播源=M3U（`/live` 页）；两类源独立管理。
  - **订阅/分享**：一份订阅 JSON 可同时下发点播+直播源，兼容 LibreTV-SourceList JSON 与 TVBox 配置并自动识别；部署者可用 `DEFAULT_SOURCES` 预置最多 50 个源（带“部署者预置”标记，用户可取消不可删）。
  - 首页推荐源（豆瓣/Bangumi/影视榜单）是独立配置，与点播源解耦；支持多源并发搜索控制、管理/用户体系、访问密码、Docker/Vercel 部署。
- **优点**：部署即用、浏览器跨端、聚合搜索/追更/榜单/管理后台/多用户/密码保护、社区活跃；空壳+订阅模式规避内置源风险。
- **不足**：浏览器播放器能力有限（无原生硬解/离线/超分/复杂字幕/弹幕渲染）；依赖自建服务器；源质量与广告不可控；无 TVBox 级直播/EPG；弹幕需额外 danmu_api 后端。
- **协议**：LibreTV AGPL-3.0；MoonTV/KatelyaTV MIT。

### 2.3 Stremio + Addon 生态
- **Stremio**：跨平台（Windows/macOS/Linux/Android/iOS/Android TV/Tizen/LG/Web）影视聚合客户端；核心是 **Addon 协议**：addon 通过 HTTP 提供 `manifest`、`catalog`（发现/榜单）、`meta`（详情/剧集）、`stream`（片源）、`subtitles`（字幕）；用户可按 URL 安装/卸载 addon，Discover 页浏览各 catalog，Library 管理收藏与进度，支持 Trakt 同步、外部播放器、字幕插件。
- **Torrentio**：最知名 Stremio addon，聚合大量 BT 索引站（YTS/EZTV/1337x/TPB/TorrentGalaxy/Nyaa 等），按标题/集数实时返回磁力/种子流，可配置过滤（分辨率/种子数/语言）并集成 Real-Debrid/Premiumize/AllDebrid 等 Debrid 服务加速。
- **优点**：协议开放、元数据与片源彻底解耦、插件生态全球最大、跨平台、书签库/进度同步、BT/Debrid 即插即用。
- **不足**：中文影视源少、直播/EPG 弱、无内置刮削/媒体库；依赖第三方 addon 稳定性与合规性；客户端闭源/开源状态依平台而异（不复制其代码即可）。
- **可借鉴**：addon manifest 自描述 + 按能力（catalog/meta/stream/subtitles）拆分 + 用户可安装 URL 的插件市场思路。

### 2.4 媒体服务器与播放器（体验标杆）
- **媒体服务器**：
  - **Jellyfin**（开源 GPL-2.0）、**Emby**（闭源+付费/白名单）、**Plex**：扫描硬盘、TMDB/TVDB 刮削海报墙、多用户/家长控制、转码、客户端覆盖全平台、插件生态。
  - 优点：媒体库管理/刮削/多用户/转码/跨端进度最成熟；不足：需自建服务器、公网访问与转码硬件门槛、Emby/Plex 收费或限制客户端。
- **Apple 生态播放器**：
  - **Infuse**：格式/解码最强（原生杜比视界）、SMB/WebDAV/NFS/云盘/Emby/Jellyfin/Plex、TMDB 刮削、iCloud 同步、字幕下载与样式强；付费订阅。
  - **VidHub**：本地/NAS/WebDAV/网盘/媒体服务器统一入口，刮削+多端同步，Apple 全家桶体验好。
  - **SenPlayer / nPlayer** 等：强解码、字幕/手势/协议支持。
  - 优点：解码、杜比、字幕渲染、直连网盘/WebDAV、刮削与同步体验是 StarVeil 播放器的体验标尺；不足：Apple 单生态/付费/无公开源聚合。
- **弹弹play（PC 全功能播放器）**：
  - 本地高清视频 + 在线弹幕：拖入文件自动匹配弹幕（官方源 + 第三方网站弹幕），支持几乎全部视频格式；弹幕搜索/加载/发送一站式。
  - 智能识别与媒体库：不同字幕组/清晰度文件自动识别作品与集数，同剧集共享同一弹幕库；媒体库自动分类、定时维护、多模板视图、文件浏览器。
  - AI 字幕：离线语音识别生成字幕 + AI 翻译任意语言。
  - BT 下载、远程访问（PC 变家庭媒体服务器）。
  - 数据库：以 AniDB 为基础 + Bangumi（日剧/电影）+ 2024 年起接入 TMDB 补充。
  - 优点：本地文件识别→弹幕池→媒体库→AI 字幕→BT→远程访问闭环，是“本地/网盘影视 + 弹幕”的最佳参考；不足：桌面为主、无在线聚合源生态。
- **自动化工具链**：Sonarr（剧集）/Radarr（电影）/Prowlarr（索引器）/Bazarr（字幕）/qBittorrent/Aria2，代表“追更监控 + 自动下载 + 整理 + 字幕”的完整自动化，值得在“追更/下载”设计中借鉴。

### 2.5 网盘与资源聚合
- **Alist**（开源，WebDAV/网页文件列表，聚合阿里云盘/115/夸克/PikPak/OneDrive/Google Drive 等）：把网盘变成可挂载的 WebDAV/文件源，客户端可当媒体源读取。
- **小雅 Alist/Emby**：基于 Alist 魔改的资源聚合（非开源），整合公开阿里/115/夸克/PikPak 共享资源，Docker 一键部署，提供 WebDAV/TVBox/Emby 接口，自动转存/直链播放；代表“开箱即用网盘影音库”，但版权与合规风险高。
- **CloudDrive2 / Rclone / WebDAV**：挂载网盘到本地或 WebDAV，供播放器/媒体服务器读取。
- **可借鉴**：把 WebDAV/Alist/Emby/Jellyfin 当作统一媒体源接入；网盘直链/转存需谨慎（合规提示+用户自配）。

### 2.6 基础设施
- **元数据**：TMDB（影视主源，多语言）、TVDB（剧集顺序补充）、Bangumi（动画）、豆瓣（榜单/短评，需注意无官方开放 API 与 ToS/频率限制）、OMDb、IMDb ID 映射。
- **进度/收藏**：Trakt、Simkl、Bangumi、豆瓣（非官方）。
- **弹幕**：弹弹play 开放平台（官方/第三方弹幕、按作品/集数匹配）；danmu_api（MoonTV 系自建弹幕后端）。
- **字幕**：OpenSubtitles、Assrt、SubHD、射手（历史）等；支持程序化搜索/下载/时间轴调整。
- **直播**：M3U/TXT/DIYP JSON 源、XMLTV EPG、台标映射、catchup 回看、tv-mixproxy（单仓/多仓混合代理、EPG 混合、M3U 规范化、频道名清洗）。

---

## 3. 功能矩阵（影视，截至 2026-12）

| 能力 | TVBox/FongMi | 影视仓 | MoonTV 系 | LibreTV | Stremio | Jellyfin/Emby | Infuse/VidHub | 弹弹play | StarVeil 目标 |
|---|---|---|---|---|---|---|---|---|---|
| 形态 | Android/TV 壳 | Android/TV 壳 | Web 自托管 | Web 自托管 | 全平台客户端 | 媒体服务器+客户端 | Apple 播放器 | PC 播放器 | **全平台客户端 + 可选自托管** |
| 点播源 | 配置/多仓+CMS+Spider | 多仓+换源 | 聚合 CMS+管理后台 | 空壳+CMS 源+订阅 | Addon(stream) | 本地库 | 本地/WebDAV/网盘/Emby | 本地/BT/远程 | **CMS 适配+规则+Addon 协议+多仓** |
| 直播/EPG | ✅ 强 | ✅ | 部分(Plus) | M3U `/live` | 弱 | 需 PVR/插件 | 无 | 无 | ✅ M3U/TXT/JSON+XMLTV/DIYP |
| 元数据刮削 | 弱 | 弱 | 豆瓣/Bangumi 榜单+详情 | 豆瓣/Bangumi 榜单 | Addon meta | ✅ TMDB/TVDB | ✅ TMDB | ✅ 自动识别入库 | ✅ TMDB+TVDB+Bangumi+本地 NFO |
| 弹幕 | 部分(OKPro) | 部分 | danmu_api | ❌ | addon | ❌ | ❌ | ✅ 强 | ✅ 弹弹play+本地/在线匹配 |
| 字幕 | ✅ | ✅ | 基础 | 基础 | addon | 基础/插件 | ✅ 强 | ✅ 强+AI 字幕 | ✅ 内嵌/外挂/自动下载/样式 |
| 离线/下载 | 下载 | 下载 | M3U8 下载 | ❌ | 缓存/外部 | 下载/转码 | 网盘/直连 | BT 下载 | ✅ 分片/BT/离线弹幕 |
| 网盘/WebDAV | 部分 | 部分 | 部分 | ❌ | Debrid addon | 插件 | ✅ | 远程访问 | ✅ WebDAV/Alist/Emby/Jellyfin |
| 多用户/管理后台 | ❌ | ❌ | ✅ | ✅ | ❌ | ✅ | ❌ | ❌ | ✅ 可选服务端多用户 |
| 追更/日历 | 收藏/记录 | 收藏 | ✅ 追更+新番日历 | 收藏/历史 | Library/Trakt | 库/更新 | 库 | 关注/历史 | ✅ 追更+更新提醒+日历 |
| 跨平台 | Android/TV | Android/TV | 浏览器 | 浏览器 | ✅ 全平台 | ✅ 全平台 | Apple | Windows | ✅ Android/Win/macOS/Linux/iOS/TV |
| 协议 | GPL-3.0(FongMi) | 闭源 | MIT | AGPL-3.0 | 客户端依平台 | GPL-2.0/闭源 | 闭源付费 | 闭源免费 | 待定 |

---

## 4. 各软件“最值得整合的优点”

| 来源 | 整合点 | StarVeil 落点 |
|---|---|---|
| TVBox 系 | 单仓/多仓配置模型、配置接口 URL 订阅、站点/解析/直播三段配置、遥控器/网页遥控/Android Auto、DLNA 投放接收 | 影视订阅管理器（单仓/多仓/自动更新）、TV 交互模式、遥控/投屏 |
| FongMi/TV | 跨站搜索、无痕模式、片段跳过、画中画/后台音频、直播分组/节目单/线路切换、CatVodSpider 多语言爬虫思路 | 播放器体验清单、直播模块、爬虫规则兼容（优先 JS/WASM，不执行未知 jar） |
| 影视仓 | 多仓切换、换源体验 | 多仓 UI、按剧集记住上次可用源 |
| MoonTV 系 | 追更（总集数/未看/今日新更）、豆瓣榜单/短评、管理后台、Redis 同步进度、M3U8 多线程下载、danmu_api、直播超分/EPG Timeline | 追更中心、榜单页、可选服务端、下载器、弹幕后端、直播增强 |
| LibreTV | 空壳设计、点播源(Apple CMS)与直播源(M3U)独立管理、订阅 JSON 兼容 TVBox 自动识别、`DEFAULT_SOURCES` 预置源标记、推荐源独立配置、多源并发搜索控制 | 统一 Source 模型（VOD/Live 独立）、订阅导入兼容、预置源安全边界、并发搜索调度 |
| Stremio/Torrentio | Addon 协议（manifest/catalog/meta/stream/subtitles）、按 URL 安装、BT/Debrid 流式播放 | Addon 协议适配层、片源/字幕/榜单可作为 addon 接入、BT 流式播放 |
| Jellyfin/Emby/Plex | 媒体库扫描/刮削/转码/多用户/家长控制/客户端覆盖 | 本地媒体库与刮削、可选服务端转码、多用户 |
| Infuse/VidHub/SenPlayer | 杜比视界/硬解/字幕样式/直连 WebDAV/网盘/媒体服务器/iCloud 同步 | 播放器解码与字幕体验标尺、直连协议支持、多端同步 |
| 弹弹play | 本地文件自动识别作品/集数→共享弹幕池→媒体库定时维护、AI 字幕/翻译、BT 下载、远程访问、AniDB+Bangumi+TMDB 数据库 | 本地媒体库与弹幕匹配引擎、AI 字幕（P3）、桌面端媒体服务器模式 |
| Alist/小雅 | 网盘挂载 WebDAV、Emby/TVBox 接口、聚合资源索引 | WebDAV/Alist 源适配、网盘直链（用户自配+合规提示） |
| 自动化工具链 | 追更监控→索引→下载→整理→字幕全自动 | 服务端定时追更/下载（P3）、命名与目录整理规范 |

---

## 5. StarVeil 影视模块整合方案

### 5.1 产品定位（与番剧统一）
**StarVeil = 规则驱动的全平台二次元 + 影视观看客户端，默认空壳、local-first、可选自托管。**
- 对个人：装完填订阅/装规则即可搜片、看直播、追更、弹幕、字幕、下载、投屏。
- 对 TV：遥控器/焦点导航、直播、网页遥控、DLNA。
- 对家庭/小圈子：可选 `starveil-server`（Docker）提供管理后台、多用户、共享进度、远程下载、订阅分发、Web 端观看。
- 对生态：兼容 Apple CMS / TVBox 配置 / LibreTV 订阅 / Stremio addon / M3U+EPG，规则/订阅有健康检查与自动剔除。

### 5.2 统一内容模型（在番剧模型上扩展）
```
Work { id, kind: anime|tv|movie|variety, title{zh,en,...}, year, poster, backdrop,
       overview, genres, cast, rating, externalIds{tmdb,tvdb,imdb,bangumi,douban},
       seasons[] }
Season { index, episodes[] }
Episode { index, number, title, airDate, still, overview, sources[] }
MediaSource { kind: online|hls|cms|addon|bt|webdav|alist|emby|jellyfin|local,
              quality, codec, audio, subtitleTracks[], headers, url|magnet|playInfo }
LiveChannel { id, name, group, logo, streamUrls[], epgId, catchup }
EpgEntry { channelId, title, start, end, desc, replayUrl? }
DanmakuPool { workId, episodeKey, provider, entries[] }
```
- ID 映射：`tmdb/tvdb/imdb/bangumi/douban` 互转表 + 本地文件/采集站条目模糊匹配（归一化标题+年份+集数）。
- 分类：`anime / tv / movie / variety / live`，同一详情页可混合展示多源。

### 5.3 影视源接入（核心差异化：兼容层 + 规则双引擎）
1. **Apple CMS 适配器（一等公民）**
   - 兼容 V10/V8 采集站：`ac=list`（分类/列表）、`ac=videolist`（详情/搜索）、`t`/`wd`/`pg`/`h`/`ids`；解析 XML/JSON 两种返回；字段映射（vod_name/vod_pic/vod_play_url/vod_play_from/vod_content 等）。
   - 支持多线路（vod_play_from 分隔）与多集播放地址（`名称$URL#名称$URL`）。
   - 源质量评分：延迟、成功率、线路数、广告特征、清晰度标签。
2. **通用 VOD 规则（复用番剧 L1/L2/L3 双引擎）**
   - L1 声明式：search/detail/play 三段，XPath/CSS/JSONPath/正则；L2 标准管线注入 HTTP/WebView/Cookie；L3 QuickJS 沙箱处理加密/签名/播放器嗅探（m3u8/flv/mp4）。
   - 支持 m3u8 master playlist 解析、AES-128/KEY 处理、fMP4/HLS 续播。
3. **TVBox 配置兼容层**
   - 导入单仓/多仓 JSON（`urls` 多仓清单、`sites` 站点、`parses` 解析、`lives` 直播、`flags`）；自动识别 CMS 站点直接走 CMS 适配器。
   - Spider 源：**不执行任意 jar**；优先支持 drpy/JS 规则在 QuickJS 沙箱内兼容运行；Java jar 源标记“需服务端/不支持”，避免恶意代码风险。
   - 多仓切换、订阅定时更新、失效仓自动提示。
4. **LibreTV 订阅兼容**
   - 识别 LibreTV-SourceList JSON 与 TVBox 配置（含点播+直播）；`DEFAULT_SOURCES` 预置源标记只读；多源并发搜索可配置。
5. **Stremio Addon 协议**
   - 实现 addon client：拉取 `manifest`（资源类型/ID 前缀/能力），按需调用 `catalog/meta/stream/subtitles`；本地展示 addon 管理（安装/卸载/排序/权限提示）。
   - 可把 StarVeil 某源导出为 addon（P3），复用生态。
6. **媒体服务器/网盘源**
   - Emby/Jellyfin 登录与媒体库浏览/续播；WebDAV/SMB/NFS/Alist 直连；本地文件库（文件名解析+NFO 刮削）。
   - 网盘：仅支持用户自行配置的 WebDAV/Alist 或官方 API；不做内置共享资源池，风险提示。
7. **直播源**
   - 导入 M3U/TXT/DIYP JSON；XMLTV(EPG) 与 DIYP JSON EPG；台标模板、频道名清洗/归一化/合并、分组、频道收藏/隐藏、线路测速与自动切换、回看 catchup。
   - 可选直播代理/混合服务（参考 tv-mixproxy：混合多源 EPG/M3U、规范化属性、注入 tvg-url）。
8. **源治理**
   - 源健康检查（定时批量探测、首帧延迟、解析失败分类、广告特征检测）；失败自动降级/禁用并反馈；按剧集/集数记忆最后可用源；订阅/规则仓库版本化、镜像、签名。

### 5.4 元数据与刮削
- **主源 TMDB**：多语言标题/海报/背景/演员/类型/关键词/合集/推荐/趋势榜；**TVDB** 补充长剧集顺序；**Bangumi** 处理动画；**豆瓣** 榜单/短评作为可选展示（缓存+限频+合规提示）；OMDb 兜底评分。
- **本地刮削**：文件名解析（`S01E02`、年份、分辨率、TMDB/IMDB ID、中英别名）；目录结构识别；NFO 读写兼容 Kodi/Jellyfin；海报/同人图可选；手动修正与批量重匹配。
- **追更日历**：TMDB 播出日期 + Bangumi 新番日历；今日新更/本周新番/我的追更；更新提醒。

### 5.5 元数据与播放源解耦（选源器）
- 搜索聚合：并发请求所有已启用源（CMS/规则/Addon/媒体服务器），统一归一化到 `Work`；去重、按标题/年份/类型匹配；并发上限/超时/取消。
- 选源评分：清晰度（4K/1080P）+ 编码兼容 + 延迟/历史成功率 + 线路稳定 + 字幕/音轨 + 广告/插播检测；支持“自动选源 / 手动线路 / 记住上次”。
- 播放兼容：libmpv 支持 HLS/DASH/FLV/MP4/MKV/HEVC/AV1；杜比视界（桌面直通/移动降级策略，参考 Infuse 体验目标但按平台能力裁剪）；多音轨/字幕轨切换；硬解开关；直播低延迟/缓冲策略。

### 5.6 弹幕、字幕与观看体验
- **弹幕**：复用番剧弹幕管线（弹弹play 开放平台 + 可选自建 danmu_api/星幕服务）；匹配键：TMDB/IMDB/Bangumi/豆瓣/标题+年份+集数；本地文件自动识别 → 共享弹幕池（借鉴弹弹play）；时间轴偏移、简繁转换、屏蔽词/正则/用户屏蔽、密度/防刷、云过滤；支持发送（P2）。
- **字幕**：libass 渲染内嵌字幕；外挂字幕自动加载（同目录同名/subs）；OpenSubtitles/Assrt 等自动搜索下载（用户配置 API Key）；双语/简繁/样式/延迟偏移/位置；AI 字幕与翻译（弹弹play 式离线 ASR）放 P3。
- **播放体验清单**（对标 FongMi/Infuse/VidHub/弹弹play）：倍速、跳过片头片尾（手动/规则/自动探测 P2）、画中画、后台音频、手势、下一集自动连播、截图、外部播放器、DLNA/AirPlay 投屏、一起看 SyncPlay（复用番剧）、无痕模式、Android Auto/网页遥控（TV 场景）。
- **下载与离线**：M3U8 多线程分片下载 + 断点续传（参考 MoonTV）、BT 下载与做种（复用番剧 P2 BT 引擎）、离线弹幕/字幕打包、命名与目录整理（参考 Sonarr/Radarr 规范）、编码兼容策略（HEVC/AV1 提示）；下载任务队列/限速/定时。
- **广告与恶意内容防护**：m3u8 插播广告分片识别/跳过（规则+域名黑名单+时长特征）、WebView 仅白名单域名、禁止任意脚本/ jar、HTTPS 校验、下载文件类型审计。

### 5.7 追更与自动化
- 追更列表：收藏即追更，显示总集数/已看/未看/今日新更；更新提醒（本地通知）。
- 播放进度自动同步（local-first）：跨端续播；继续观看首页模块。
- 可选服务端自动追更/下载：定时检查 TMDB/Bangumi 更新 → 选源 → 加入下载队列 → 完成后入库/通知；与外部自动化（Sonarr/Radarr/qBittorrent）Webhook 对接放 P3。

### 5.8 可选自托管服务端（借鉴 MoonTV/LibreTV/Emby）
- 形态：单二进制/Docker Compose 一键部署；Web 管理后台 + 可选 Web 播放端（hls.js/ArtPlayer 或复用 StarVeil Web 构建）；访问密码/用户注册开关（参考 MoonTV/LibreTV 安全教训）。
- 能力：
  - 订阅/规则分发与镜像（CMS 源、TVBox 配置、M3U/EPG、Addon URL），客户端扫码/URL 接入；
  - 多用户/角色（管理员/成员/儿童模式），共享追更/进度/片单；
  - 元数据缓存、图片代理、CORS/跨域代理、源健康探测；
  - 服务端下载/转码（可选 ffmpeg）、远程访问（媒体服务器模式，参考弹弹play 远程访问）；
  - 客户端与服务端冲突合并策略（与番剧同步模块共用）。
- 原则：**客户端不依赖服务端也能完整使用**（local-first）；服务端是可选增强，避免 MoonTV/LibreTV“必须自建”的门槛。

### 5.9 技术选型补充（影视）
| 维度 | 建议 | 依据 |
|---|---|---|
| 客户端 | 复用 Flutter + media_kit(libmpv) | 全平台、HLS/DASH/字幕/shader 成熟；Android TV 需焦点/遥控适配 |
| 元数据缓存 | SQLite + 可选服务端 Redis | 客户端离线可用；服务端多用户共享 |
| 规则/脚本 | Dart 规则引擎 + QuickJS 沙箱 + WebView 宿主 | 复用番剧引擎；兼容 drpy/JS spider 思路 |
| 直播 | libmpv + EPG 时间线自绘 | 参考 FongMi/MoonTVPlus |
| 下载 | HTTP 分片（M3U8/MP4）+ libtorrent | 复用番剧下载/BT |
| 服务端 | Go/Dart(Shelf)/Node 均可，倾向 **Go 单二进制** | Docker 一键部署、低占用、易做代理/定时任务/转码调度 |
| Web 端 | 若需要：Next.js 或 Flutter Web | 参考 MoonTV/LibreTV；避免与客户端重复造轮子，优先做管理后台+简单播放页 |

---

## 6. 分阶段路线图（影视模块）

| 阶段 | 目标 | 内容 | 验收 |
|---|---|---|---|
| V0（在番剧 P0 后 2-3 周） | 影视能搜能看 | `Work/Episode/MediaSource` 模型扩展；Apple CMS 适配器；通用 VOD 规则（L1）；TMDB 元数据；聚合搜索/详情/选集/线路/播放（libmpv）；豆瓣/Bangumi 榜单；追更/历史；WebDAV 备份；弹幕（弹弹play） | 10+ CMS 源可用；首帧 < 2s；剧集续播准确 |
| V1（4-6 周） | 生态兼容 + 直播 + 体验 | TVBox 单仓/多仓导入（CMS + lives + drpy/JS 规则沙箱）；LibreTV 订阅兼容；M3U/TXT/JSON 直播 + XMLTV/DIYP EPG + 台标/频道清洗/线路切换；字幕自动下载；m3u8 广告过滤；源健康/自动降级；本地媒体库文件名识别+NFO 刮削；Emby/Jellyfin/WebDAV/Alist 源；下载（M3U8 分片/BT） | TVBox 多仓导入成功率 ≥ 90%；直播切台 < 1.5s；坏源自动剔除 |
| V2（6-8 周） | 协议与自托管 | Stremio addon 协议适配（manifest/catalog/meta/stream/subtitles）；可选 Go 服务端（Docker 一键、管理后台、多用户、订阅分发、图片/元数据缓存、远程下载、简单 Web 播放）；TV/遥控/网页遥控/Android Auto；追更日历/提醒；AI 字幕（P3 前置） | 服务端 1 条命令启动；客户端可纯本地运行；多端进度合并无丢失 |
| V3 | 社区与自动化 | 订阅/规则市场（评分/举报/签名/镜像）；片单/收藏分享；服务端自动追更下载；Sonarr/Radarr/qBittorrent 联动；AI 超分/补帧桌面增强（复用番剧）；杜比视界/多音轨体验打磨；iOS/TV 端上线 | 源可用率 ≥ 95%；追更自动下载成功率 ≥ 85% |

---

## 7. 风险与对策（影视特有）

| 风险 | 说明 | 对策 |
|---|---|---|
| 版权与合规风险（最高） | 影视聚合源几乎均为未授权采集站/网盘分享，DMCA/下架/法律风险远高于番剧规则 | 默认空壳不内置源；免责声明与举报下架；不托管/不存储/不转发视频；不内置网盘共享池；服务端部署默认密码+关闭注册；仅个人/自托管使用提示 |
| 采集站 API 失效/变异 | CMS 源频繁换域名、加广告、改字段 | 适配器字段容错；源健康探测+自动降级；多仓/订阅自动更新；用户可反馈 |
| 恶意爬虫/脚本 | TVBox jar 爬虫可执行任意代码；WebView 可被钓鱼 | 不执行未知 jar；JS 规则 QuickJS 沙箱 + 域名白名单 + 权限声明；禁止下载可执行文件；HTTPS 校验；仓库签名 |
| 广告与低质源 | 采集站插播广告、赌博弹窗、低清源 | 源评分（清晰度/延迟/广告特征）；m3u8 广告分片过滤；WebView 拦截弹窗；自动选优源并记忆 |
| 豆瓣/第三方数据 | 豆瓣无官方开放 API，抓取有 ToS/频率风险 | 优先 TMDB/Bangumi；豆瓣榜单缓存+限频+可关闭；不抓取用户隐私数据 |
| 直播源不稳定/版权 | M3U 源易失效；央视/卫视流版权 | 多源合并/测速/自动切换；用户自配源；不内置频道源；频道名清洗与 EPG 映射容错 |
| 网盘直链/转存 | 分享链接违规、账号风控 | 仅支持用户自有网盘/WebDAV/Alist；不做共享资源池；明确风险提示 |
| 开源协议 | LibreTV AGPL-3.0、FongMi GPL-3.0、Jellyfin/Kodi GPL、MoonTV/KatelyaTV MIT、Alist AGPL | 不复制 AGPL/GPL 代码；只借鉴协议/接口/产品设计；StarVeil 协议立项即定（倾向 AGPL-3.0 或自研代码+独立协议） |
| 性能与体积 | 元数据图片/剧集列表/直播 EPG 体量大；移动端硬解/杜比适配复杂 | 图片代理与缓存、分页/懒加载、服务端缓存可选；按平台裁剪增强功能；GPU/解码能力探测 |

---

## 8. 参考来源

- TVBox 生态与配置：https://github.com/jiji262/awesome-tvbox ｜ https://github.com/FongMi/TV/ ｜ FongMi 开发文档 https://t4tv.hz.cz/index.html
- 影视仓/多仓资料：https://github.com/noimank/tvbox
- MoonTV：https://github.com/MoonTechLab/LunaTV ｜ https://github.com/Stardm0/MoonTV ｜ https://github.com/samqin123/MoonTV ｜ https://github.com/mtvpls/MoonTVPlus
- KatelyaTV：https://github.com/katelya77/KatelyaTV
- LibreTV：https://github.com/LibreSpark/LibreTV ｜ Wiki Data Sources / Configuration
- Stremio / Torrentio：https://www.stremio-addons.com/torrentio.html ｜ https://torrentio.dev/
- 弹弹play：https://www.dandanplay.com/ ｜ https://doc.dandanplay.com/function/media-library.html ｜ 数据库说明
- 媒体库/播放器对比：https://www.einverne.info/post/927.html ｜ https://sspai.com/post/111498
- Alist/小雅：https://alist-repo.github.io/docs/zh/guide/webdav.html ｜ https://github.com/monlor/docker-xiaoya
- tv-mixproxy（直播源/EPG 混合）：https://github.com/wayjam/tv-mixproxy

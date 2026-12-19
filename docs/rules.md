# StarVeil 规则与订阅使用指南

[返回工程说明](../README.md) · [XPath 示例](../examples/xpath.json) · [CSS 示例](../examples/css.json) · [API 示例](../examples/api.json) · [播放接口示例](../examples/play-api.json) · [播放页示例](../examples/play-page.json) · [原生 JSON v1 示例](../examples/source.json)

## 1. 从添加来源到播放

1. 进入「我的 → 规则设置」或顶栏「设置 → 规则管理」。本地 JSON 选择「导入规则文件」。单条在线 JSON 或仓库索引选择「添加订阅或仓库」。
2. 如果读取的是仓库，点选一条规则，或选择「仅保存仓库」以后再选。预览名称、版本、请求域名和解析模式，确认后添加。相同名称的选择器规则使用同一个来源 ID，替换前请核对域名。
3. 进入「搜索」，关闭「仅搜索本机记录」，输入标题并提交。点封面进入详情并自动加载分集。长按封面会直接续播，或从第一集未看的正片开始。仅搜索本机记录时不自动请求分集。
4. 从 Bangumi 资料页进入时，点「查找来源并播放」。相同 Bangumi ID 的结果直接加载并播放。没有 ID 的目录条目列在「未标注 Bangumi ID · 请核对」，核对标题和季度后点「关联并播放」。加载成功才记住关联，以后可在同一页面解除。显式提供其他 Bangumi ID 的结果不会按同名合并。
5. 选择正片或特别篇。缺少明确编号的条目进入「待核对与人工关联」。播放页可手动切换线路。两条不同资源需要相同且非空的 `cut` 才允许自动换线，`cut` 应表示时间轴一致的剪辑版本。

**不用安装规则就能试跑。** 在「我的 → 规则设置 → 新建或粘贴规则」的空白编辑器中选「播放接口示例」或「播放页示例」，点「校验并预览 → 离线调试 → 载入示例 → 运行三步」。前者演示 JSON 搜索、表单选集和播放接口，后者演示从 HTML 页面读取同源接口。运行后可查看匹配次数，返回并取消即可。

示例中的 `example.org` 域名仅用于说明格式。导入它们可查看规则预览，不能直接观看。实际使用时只填入你有权访问的来源。

### 粘贴、编辑和分享

「新建或粘贴规则」接受单条 JSON、JSON 数组或多条 `kazumi://` 链接。总输入上限 2 MiB，一次最多 100 条。长链接可以折行，批量预览会拒绝重复标识。每条都需要确认才会安装，取消不影响已经确认的条目。

**按字段编辑。** 新建时可从 XPath、CSS、API、播放接口、播放页和 JSON v1 六个模板开始。打开已有规则时默认显示 JSON。点「表单」可在单条规则上编辑基础信息、搜索、详情、选集和播放解析。API 的查询参数、请求头与请求体可分开填写 JSON。原生 JSON v1 提供基础信息与分集目录两页。未改动的扩展字段会保留。改换解析方式后，转回 JSON 或预览前请核对将停用的配置，例如 POST 切到 GET 会移除请求体。

**预览与另存。** 「校验并预览」会检查格式、选择器和请求配置。要保留原规则，请点「另存为」，为目录规则指定新名称，为 JSON v1 指定新 ID。已有标识不能用于副本。取消预览会保留当前草稿。直接替换已订阅来源会解除原订阅。

**复制已安装规则。** 复制按钮只读取已安装版本，不包括编辑草稿。普通 XPath 或 API 规则复制为 `kazumi://` 链接，含 StarVeil 播放选择器或播放接口扩展的规则、CSS 和原生 JSON v1 复制为 JSON。链接是 Base64 编码的完整配置。确认框会提示常见凭据、签名参数和本机或内网地址，无法识别所有敏感信息。选择「仍然复制」会保留原值，分享前请人工核对。应用不会自动读剪贴板或接管系统链接。

## 2. 订阅和仓库

单条订阅直接返回一个 JSON 规则对象。仓库返回 JSON 数组，支持与 Kazumi 仓库相同的名称索引，也可明确指定同源相对路径。

```json
[
  {"name": "alpha", "version": "1.0"},
  {"name": "另一个目录", "version": "1.1", "url": "rules/beta.json"}
]
```

若索引位于 `https://media.example.org/catalog/index.json`，第一项读取同目录的 `alpha.json`，第二项读取 `rules/beta.json`。标记 `deprecated: true` 的条目会跳过。仓库索引和条目文件须同源。只保存仓库不会自动安装全部规则。

「检查更新」会读取已订阅的单条规则并预览变化。替换配置时保留停用状态，并在 SQLite 事务中保存旧配置与订阅地址。解析、校验失败或取消确认时继续使用当前配置。「回退版本」只保留一个历史版本。更新由用户手动发起，当前没有定时任务、仓库签名或自动批量更新。订阅 URL 和配置保存在本机，请勿填写带私密凭据的链接。

如果旧版保存的配置未通过当前校验，片库仍可打开。规则管理将该来源标为「规则需修正」，暂停查询。点击它可编辑原文，修正后保持来源标识不变并确认替换。取消会保留原记录。回退到不兼容的版本时会保留当前配置。

## 3. 支持哪些规则

| 环节 | 支持范围 | 限制 |
|---|---|---|
| 请求 | HTTPS GET、表单或 JSON POST，UTF-8，单次 12 秒，响应最多 2 MiB | 不跟随重定向，不接受账号、Cookie 和鉴权请求头，不执行脚本或处理交互验证 |
| 搜索 | XPath、CSS、JSON API，关键词变量 `@keyword` | 根据搜索结果提取标题和条目来源，最多处理前 100 条，暂不翻页 |
| 选集 | XPath、CSS、嵌套 JSON 或 `delimited` 分隔字符串，可与搜索模式混合使用 | 处理前 40 个线路分组，分隔字符串最多检查 4096 个分集条目 |
| 播放 | HTTPS 直链、视频标签、页面内嵌 JSON、播放接口、页面指定的同源 JSON 接口 | 常规解析最多请求一次页面和一次接口 |
| 手动网页解析 | 在系统 WebView 中运行已读取页面的内联脚本 | 仅在播放器确认后运行。无法加载外部脚本、登录会话或交互验证 |
| 播放反馈 | 各来源上次搜索是否成功、耗时、手动重试、同版线路回退 | 状态来自本次运行中的实际请求，不代表长期可用率 |

### HTML 搜索与选集

`baseURL` 是站点根地址。默认 `searchMode`、`chapterMode` 均为 `xpath`。StarVeil 额外支持把任一项设置为 `css`。两种 HTML 模式共用以下字段。

| 字段 | 作用 |
|---|---|
| `searchURL` | 搜索请求地址，必须含 `@keyword` |
| `searchList` | 选择每个搜索结果的外层容器 |
| `searchName`、`searchResult` | 在单个容器中取标题文字与详情链接的 `href` |
| `chapterRoads` | 选择线路分组，省略时视为一个分组 |
| `chapterResult` | 在各自分组内读取每集链接的文本和 `href` |
| `bangumiPath` | 可选扩展，读取元素 `data-bangumi` 或 XPath 属性节点的值 |
| `usePost` | HTML 搜索设为 `true` 时把 `searchURL` 的查询字段移入表单，保留重复字段 |
| `useWebview` | 设为 `false` 时不提供手动网页解析。省略或设为 `true` 时仍需逐次确认 |
| `playSelector` | 播放页 CSS 选择器，默认查找视频的 `src`，未找到时尝试 `data-src` |
| `playAttribute` | 配合自定义选择器读取 `src`、`href`、`content` 或 `data-*` 属性 |
| `playJsonPath` | 配合自定义选择器，从选中的文本或属性里的 JSON 提取地址 |

`.` 表示当前节点。条目内部以 `//` 开头的 XPath 按当前容器相对求值。支持常见节点、属性、索引、`contains()` 等选择器和 `@class*='片段'` 简写。HTML 先按 HTML5 解析，再转换为节点树，实际结构可能与浏览器脚本运行后不同。

下列固定样例与 `examples/xpath.json`、`examples/css.json` 配套，也用于回归测试。

```html
<article class="work" data-bangumi="37">
  <h3><a href="/a">潮汐列车</a></h3>
</article>
```

```html
<ul class="episodes first">
  <li><a href="/1.mp4">第01集</a></li>
  <li><a href="/2.mp4">2</a></li>
  <li><a href="/sp">SP1</a></li>
</ul>
<ul class="episodes">
  <li><a href="/1-b.m3u8">第1话</a></li>
  <li><a href="/extra">预告</a></li>
</ul>
```

预期得到第 1 集两条线路、第 2 集一条线路、特别篇一条和一个待核对条目。`37` 是本地测试用数字，不表示示例作品的真实条目编号。

### API 请求

`searchApiConfig.request`、`chapterApiConfig.request` 和 `playApiConfig.request` 使用相同结构。搜索可用 `@keyword`，选集可用 `@source`，播放可用 `@source` 和 `@episodeUrl`。变量放在值中，域名固定。相对请求地址以 `baseURL` 为基准。导入预览列出目标域名、方法、请求体格式和自定义请求头名称。

| 字段 | 格式 |
|---|---|
| `method`、`url` | 方法默认 GET，也可用 POST。地址必填 |
| `query` | 追加到 URL 的字段对象，同名字段覆盖 URL 原值。数组编码为重复字段 |
| `bodyType`、`body` | 默认 `none` 且无请求体。POST 可选 `json`，按原结构保留数字、布尔和数组，或选 `form`，传字段对象 |
| `headers` | 仅允许固定的 `Accept`、`Accept-Language`、`User-Agent` 和与请求体匹配的 `Content-Type`。自动生成 JSON 和表单的内容类型。请求头不会转发给媒体服务器 |

### JSON API 与混合解析

`searchMode: api` 使用 `searchApiConfig` 中的 `request`、`listPath`、`namePath`、`sourcePath`。`sourceTemplate` 可以将 `@source` 展开为详情地址，便于配合 XPath 选集。可选的 `bangumiPath` 在当前搜索条目中读取数字 ID。

`chapterMode: api` 使用 `chapterApiConfig` 的 `request`、`roadsPath`、`roadNamePath`、`episodesPath`、`episodeNamePath`、`episodeUrlPath`。省略 `roadsPath` 时从响应根读取分集。配置 `episodePage` 后可以用 `variables` 中的根节点字段、`@source`、`@episodeUrl`、从零开始的 `@roadIndex` / `@episodeIndex` 和从一开始的 `@roadNumber` / `@episodeNumber` 生成播放页面地址。

JSONPath 支持 `$`、`.field`、`['带点的键']`、`[0]` 和 `[*]`。不支持递归、切片、过滤表达式及求值函数。`directMedia: true` 可标明选集结果已经是无常见视频后缀的媒体直链。对于 HTML 页面，请保持该选项关闭。

### 分隔字符串选集

把 [API 示例](../examples/api.json) 中的 `chapterApiConfig` 替换为以下配置，使用「规则调试 → 载入示例」可以离线试跑。

```json
{
  "request": {"url": "https://media.example.org/api/shows/@source"},
  "format": "delimited",
  "roadNamesPath": "$.names",
  "roadEpisodesPath": "$.episodes",
  "roadSeparator": "$$$",
  "episodeSeparator": "#",
  "fieldSeparator": "$"
}
```

响应示例为 `{"names":"A$$$B","episodes":"01$/watch/1#02$/2.mp4$$$01$/1-b.mp4"}`。三个分隔符可省略，默认值如上，必须非空且互不相同。每项按第一个字段分隔符拆开，空线路、损坏条目不会改变模板的原始下标。缺少标题时进入待核对分组。也可以配置 `episodePage` 生成地址。

### 播放地址怎么取

常见媒体后缀（如 MP4、M3U8）和 `directMedia: true` 会直接交给播放器，不额外请求页面。其余分集可按下面的方式配置。以下播放字段是 StarVeil 扩展，放在规则顶层。播放、预加载和下载使用同一套解析逻辑，解析出的临时媒体地址不存入历史。

**页面内嵌数据。** 页面提供 `<script id="player" type="application/json">{"streams":[{"src":"/1.m3u8"}]}</script>` 时，可以使用以下配置。

```json
{
  "playSelector": "script#player",
  "playJsonPath": "$.streams[0].src"
}
```

选择器默认读取节点文本。如果数据在属性中，另设 `playAttribute`。允许单条 `var player = {...};`、`let`、`const` 或 `window.player = {...};` 赋值，右侧必须是完整的 JSON 对象或数组。函数、表达式或多条脚本不会执行。只读取普通视频标签时可直接省略上面的配置。

**固定播放接口。** [播放接口示例](../examples/play-api.json)用查询字段把分集页完整地址 `@episodeUrl` 和条目标识 `@source` 交给已声明的接口。请在预览中确认接收方。接口响应为 `{"data":{"stream":"/1.m3u8"}}` 时，使用 `playApiConfig.urlPath` 值 `$.data.stream`。如果分集地址自身就返回 JSON，可以只填 `urlPath`，省略 `request` 和 `playSelector`。

**页面指定接口。** [播放页示例](../examples/play-page.json)先从 `<div id="player" data-api="/api/play/1"></div>` 读取接口地址，再发一次同源 GET。此模式不填 `playApiConfig.request`。离线调试分别填写播放页 HTML 和播放接口 JSON。

```json
{
  "playSelector": "#player[data-api]",
  "playAttribute": "data-api",
  "playApiConfig": {"urlPath": "$.data.stream"}
}
```

相对地址以提供该地址的页面或接口为基准。只接受不含账号信息的 HTTPS 地址。若接口跳转、返回非 JSON 或找不到媒体字段，可在「播放方案」中查看失败原因和匹配次数。

### 内嵌播放器

在编辑器「表单 → 播放解析 → 静态播放页」中填写 iframe 选择器。以下示例先在播放页定位 `#player iframe`，再从内层读取默认视频标签。

```json
{
  "playFrameSelector": "#player iframe"
}
```

- 默认只允许同源 HTTPS 框架。如果播放器固定托管在其他域名，可同时指定 `"playFrameOrigin": "https://player.example.org"`。仅接受固定来源，不填账号、路径、参数或通配符。预览会列出该域名。此字段只授权读取匹配的内嵌播放器，不扩展搜索、选集和外层播放页的范围。
- 只处理首个匹配的 iframe，优先使用 `srcdoc`，其次是 `src`，空值或 `about:blank` 时读取 `data-src`。最多增加一次 GET，不跟随重定向或递归加载下级框架。内层可搭配 `playSelector`、`playAttribute` 和 `playJsonPath`，不能同时配置 `directMedia: true` 或 `playApiConfig`。
- 离线试调分别填写外层和内层 HTML。例如外层填 `<div id="player"><iframe src="/embed/1"></iframe></div>`，内层填 `<video src="sample.mp4"></video>`。相对地址按内层页面解析，此例结果路径为 `/embed/sample.mp4`。
- 外层只有一条未配置选择器的同源 iframe 时，可在播放失败后手动确认读取。若 iframe 是由内联脚本生成，请填写 `playFrameSelector` 并留空 `playFrameOrigin`，确认后可继续解析同源子页面。脚本生成的任意跨站框架不会自动访问。

<a id="site-player"></a>
### 站内播放、登录与验证

分集列表的「网页播放」可以直接选择网页线路。已有观看记录时只列出匹配剪辑的候选。内置播放器失败后，点「原站播放」也可打开当前分集。弹窗会显示来源域名。选「站内播放」后，会把完整分集页面地址交给联网的 WebView，允许原站脚本、第三方资源和嵌入页面运行。请只对可信且有权访问的来源使用。某些网站需要在页面中手动点击播放。

点分集始终进入内置播放器。旧字段 `"preferSitePlayer": true` 现在对应「表单 → 播放解析 → 静态播放页 → 启用动态视频解析」。使用默认选择器且未指定 iframe、未关闭 `useWebview` 时生效。客户端可直接读取唯一的明文 `player_aaaa.url`，忽略下一集、非明文和带查询参数的地址。

Windows 上，若静态解析未得到可用地址，启用动态解析的规则会在临时、静音的 WebView2 环境加载该分集和第三方脚本，不使用站内登录状态。仅检测成功响应的 HTTPS 视频或 HLS 地址，不转发网页凭据。地址唯一且同源或匹配已声明的媒体域名时，关闭解析环境并交给内置播放器。规则没有额外声明媒体域名时，如发现其他域名，须手动核对并选择「仅本次使用此域名播放」。解析失败后停留在播放器，可换线。无痕模式、预加载和下载不启动临时环境。Android 暂不使用这项后台解析。

工具栏可关闭、后退、刷新。点「切换到原生播放器」时，客户端只检查原始分集页和可读取的一层同源 iframe。需要有且只有一个可见且已就绪的视频。支持 MP4、WebM、M4V 和 HLS。网页使用 `blob:` 播放时，只尝试该视频所在文档中唯一的 HLS 清单地址。多个清单、查询参数、片段或账号信息都会阻止转交。读取超时后可手动重试。

默认只接受分集页同源的 HTTPS 媒体。对于公开 CDN，可在「表单 → 播放解析 → 静态播放页」填写一个额外的媒体来源，例如 `"siteMediaOrigin": "https://cdn.example.org"`。只填写固定 HTTPS 域名，使用默认端口。导入预览和站内播放确认框都会显示该域名。它不授权跨站读取 iframe，也不扩展搜索、选集或播放页的范围。此限制检查交给播放器的入口地址，不能约束媒体服务器后续的重定向或清单内分片。

切回后沿用片库原有进度。客户端不转发网页 Cookie、授权头或 Referer，也不会把候选地址存入历史。网页播放的秒数和已看状态不会同步。依赖会话或特定请求头的媒体建议继续在网页中观看。设备无法建立独立网页环境时，可以手动选择「打开浏览器」，打开原始页面。

在「规则管理 → 原站登录与验证」选「站内打开」，可在站点首页手动登录或完成验证。搜索或加载分集受限时也会提供入口。普通 403 只提示拒绝访问。站内网页按来源标识和首页来源分别存储登录状态。相同来源更换首页域名后会使用新的网页环境，建议更换前先清理旧站数据。「清除本站网页数据」需要确认，只影响本站的本机网页登录与网页存储，不删除片库记录或系统浏览器数据。关闭、停用或替换来源时释放网页视图。重新打开可复用同一来源保存的登录状态。

站内网页和系统浏览器各自管理账号。登录状态不会传给规则引擎、下载器或其他来源，完成验证不保证应用内搜索恢复。站内网页顶层导航限制在打开页面的 HTTPS 来源，跨站身份提供方、弹窗和外部应用跳转可能不可用。无痕观看时不提供持久网页入口。Android 需要支持多配置环境及数据清理的系统 WebView。遇到兼容问题可以使用「打开浏览器」，系统浏览器可能保存历史。

<a id="webview"></a>
### 仅本次允许网页解析

当默认规则没有找到视频标签的静态地址，但播放页中包含内联脚本，播放器会先尝试其他同版线路。如果仍未成功，点「网页解析」即可核对来源域名。只有点击「仅本次允许」，应用才会把已经读取的 HTML 交给系统 WebView。取消后仍可重试或换线。仅对可信且有权访问的页面授权。

- **适用规则**　使用默认视频标签解析，未启用 `directMedia`、未配置 `playSelector` 或 `playApiConfig`，且没有设置 `useWebview: false`。该字段与 Kazumi 同名，StarVeil 只提供手动入口。原生 JSON v1 不使用 WebView。
- **输入与结果**　页面加上内容安全策略后最多 1 MiB，最多等待 10 秒。读取脚本生成的 `video` 或 `video source` 元素的 `src` 或 `data-src` 属性，相对地址以原播放页为基准。只把与播放页协议、主机和端口相同的 HTTPS 地址交给媒体播放器。
- **限制**　WebView 使用内存文档，限制页面跳转并拦截网页网络请求。客户端可按上面的规则另行读取一层 iframe。依赖外部脚本、任意远程接口、跨站动态媒体、`blob:`、登录或交互验证的页面可尝试「原站播放」。媒体内核在解析结束后单独请求视频。
- **结束条件**　取消、返回、超时、应用离开前台、来源停用或被替换时释放解析页。不会保存授权、HTML 或脚本生成的地址。调试、健康检测、下载与预加载不运行页面脚本。

[原生测试](../integration_test/video_page_test.dart)通过本地 HTML 检查延迟创建视频元素、连续解析、外部请求与跳转限制、同版换线、授权和跨站地址拒绝。Windows 需要 WebView2 运行时，Android 需要系统 WebView。

<a id="rule-debug"></a>

## 4. 规则调试与健康检测

### 离线试跑

在「规则管理」的来源下选择「规则调试」。首次导入或替换订阅时，也可以在确认窗口里点「离线调试」，退出后再决定是否安装。停用的来源仍可离线试跑。

1. 使用「载入示例」试跑项目附带的 XPath、CSS 或 API 示例规则。调试自己的规则时，请粘贴与其选择器匹配的 HTML 或 JSON 响应，每个样本最多 2 MB。原生 JSON v1 在线搜索使用分集数组。没有搜索接口的静态目录直接使用已导入的条目。
2. 点「运行三步」依次执行搜索、分集和播放方案解析。默认使用首部作品的首条资源。也可以分步执行，通过「切换」按序号选其他作品或资源。直链无需填写播放页样本。
3. 查看各步耗时、选择器命中次数、分集分类和失败原因。例如 `searchList` 命中而 `searchResult` 为零时，请检查条目内的链接节点及 `href`。搜索最多处理前 100 个候选，选集最多处理前 40 个分组。
4. 点步骤右侧的调节按钮临时修改选择器。通过编辑器「离线试调」或来源列表「规则调试」进入时，应用后会在前置步骤就绪且已有样本或结果时重跑本步。可点「恢复原选择器」撤销，或点「带回编辑器」继续编辑或另存。只带回规则配置，样本和解析结果不会写入来源。添加或替换确认框中的「离线调试」仅供试跑，需要手动重跑，退出即丢弃试调。

### 编辑中的在线试调

单条规则通过校验后，可从编辑器点「在线试调」。先核对域名，再输入关键词并手动执行。请求使用当前草稿，按搜索、分集、播放方案分步执行或连续检测，媒体响应仍需单独触发。试调不会安装草稿、运行页面脚本或累计健康统计。停用或需修正的来源请用离线试调。

### 单个来源的在线检测

在已启用来源下点「健康检测」。打开页面不会自动发请求。输入检测关键词后点「检测前三步」，也可以逐步检查。关键词将发送到页面提示的搜索域名。选集和播放页请求遵循原规则的域名、超时、大小和重定向限制。静态目录前三步只检查本机数据。停止检测会丢弃迟到的结果，并停止后续步骤。

解析成功后可以单独点「检测媒体响应」，向所选地址发送一次 HEAD 请求，不下载正片、不跟随跳转。部分媒体服务器拒绝 HEAD，405 和 501 会显示无法判断。媒体响应和规则解析分别记录，两者都不能证明完整视频可解码。

来源列表显示本次运行中最近的检测结论、耗时、通过和失败次数、无匹配次数及最近通过时间。规则通过表示所选路径能解析到 HTTPS 地址。无匹配不计为故障。更换规则版本或回退会清除该来源的统计。诊断结果只包含状态、计数和耗时等摘要，测试不会写入搜索结果、收藏、追更或观看历史。离线调试和无痕观看不计入健康统计。没有定时检测或自动停用。

## 5. 验证与参考

运行 `flutter test --no-pub test/rule_editor_test.dart test/rules_test.dart test/rule_debug_test.dart test/rule_request_test.dart test/rule_transport_test.dart test/video_page_test.dart` 检查编辑、另存、分享提醒、规则解析、关联、仓库、更新、回退、停用、调试与检测行为。测试使用本地构造的 HTML、JSON、注入响应和回环 HTTP 服务器，不依赖第三方播放站点。

规则字段参考 [Kazumi XPath 文档](https://kazumi.app/docs/rules/develop-rules/)、[API 文档](https://kazumi.app/docs/rules/develop-api-rules/) 与 [KazumiRules 仓库](https://github.com/Predidit/KazumiRules)。本客户端只实现上述子集，不保证兼容所有第三方规则。

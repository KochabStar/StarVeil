# StarVeil 规则与订阅使用指南

[返回工程说明](../README.md) · [XPath 示例](../examples/xpath.json) · [CSS 示例](../examples/css.json) · [API 示例](../examples/api.json) · [原生 JSON v1 示例](../examples/source.json)

## 1. 从添加来源到播放

1. 进入首页右上角的「来源与设置」。本地 JSON 选择「导入规则文件」。单条在线 JSON 或仓库索引选择「添加订阅或仓库」。
2. 如果读取的是仓库，点选一条规则，或选择「仅保存仓库」以后再选。预览名称、版本、请求域名和解析模式，确认后添加。相同名称的选择器规则使用同一个来源 ID，替换前请核对域名。
3. 进入「搜索」，关闭「仅搜索本机记录」，输入标题并提交。目录规则先返回作品，进入详情点「加载分集」再读取选集页面。原生 JSON v1 直接提供分集。
4. 从 Bangumi 资料页进入时，点「查找播放来源」。相同 Bangumi ID 的结果直接加载。没有 ID 的目录条目列在「未标注 Bangumi ID · 请核对」，核对标题和季度后点「关联并加载」。加载成功才记住关联，以后可在同一页面解除。显式提供其他 Bangumi ID 的结果不会按同名合并。
5. 选择正片或特别篇。缺少明确编号的条目进入「待核对与人工关联」。播放页可手动切换线路。两条不同资源需要相同且非空的 `cut` 才允许自动换线，`cut` 应表示时间轴一致的剪辑版本。

示例中的 `example.org` 域名仅用于说明格式。导入它们可查看规则预览，不能直接观看。实际使用时只填入你有权访问的来源。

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

## 3. 支持哪些规则

| 环节 | 支持范围 | 限制 |
|---|---|---|
| 请求 | HTTPS GET，UTF-8，单次 12 秒，最多 2 MiB | 不跟随规则请求重定向。POST、自定义鉴权请求头、交互验证与脚本执行未支持 |
| 搜索 | XPath、CSS、JSON API，关键词变量 `@keyword` | 根据搜索结果提取标题和条目来源，最多处理前 100 条，暂不翻页 |
| 选集 | XPath、CSS、嵌套 JSON，可与搜索模式混合使用 | 处理前 40 个线路分组。未实现 `delimited` 分隔字符串格式 |
| 播放 | HTTPS 直链，或静态 HTML 中的 `video[src]`、`video source[src]` | 不执行网页脚本，不支持依赖 WebView、登录会话或动态解析的播放器。导入成功只说明配置可以读取 |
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
| `playSelector` | 可选 CSS 选择器，在静态播放页中提取媒体元素的 `src` |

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

### JSON API 与混合解析

`searchMode: api` 使用 `searchApiConfig` 中的 `request`、`listPath`、`namePath`、`sourcePath`。`sourceTemplate` 可以将 `@source` 展开为详情地址，便于配合 XPath 选集。可选的 `bangumiPath` 在当前搜索条目中读取数字 ID。

`chapterMode: api` 使用 `chapterApiConfig` 的 `request`、`roadsPath`、`roadNamePath`、`episodesPath`、`episodeNamePath`、`episodeUrlPath`。省略 `roadsPath` 时从响应根读取分集。配置 `episodePage` 后可以用 `variables` 中的根节点字段、`@source`、`@episodeUrl`、从零开始的 `@roadIndex` / `@episodeIndex` 和从一开始的 `@roadNumber` / `@episodeNumber` 生成播放页面地址。

JSONPath 支持 `$`、`.field`、`['带点的键']`、`[0]` 和 `[*]`。不支持递归、切片、过滤表达式及求值函数。`directMedia: true` 可标明选集结果已经是无常见视频后缀的媒体直链。对于 HTML 页面，请保持该选项关闭。

<a id="rule-debug"></a>

## 4. 规则调试与健康检测

### 离线试跑

在「来源与设置」的来源下选择「规则调试」。首次导入或替换订阅时，也可以在确认窗口里点「离线调试」，退出后再决定是否安装。停用的来源仍可离线试跑。

1. 使用「载入示例」试跑项目附带的 XPath、CSS 或 API 示例规则。调试自己的规则时，请粘贴与其选择器匹配的 HTML 或 JSON 响应，每个样本最多 2 MB。原生 JSON v1 在线搜索使用分集数组。没有搜索接口的静态目录直接使用已导入的条目。
2. 点「运行三步」依次执行搜索、分集和播放方案解析。默认使用首部作品的首条资源。也可以分步执行，通过「切换」按序号选其他作品或资源。直链无需填写播放页样本。
3. 查看各步耗时、选择器命中次数、分集分类和失败原因。例如 `searchList` 命中而 `searchResult` 为零时，请检查条目内的链接节点及 `href`。搜索最多处理前 100 个候选，选集最多处理前 40 个分组。
4. 点步骤右侧的调节按钮临时修改选择器。应用后重跑该步骤及后续步骤，或点「恢复原选择器」。修改只用于本页的离线副本，不会写回文件、已安装规则或待确认的更新。

### 单个来源的在线检测

在已启用来源下点「健康检测」。打开页面不会自动发请求。输入检测关键词后点「检测前三步」，也可以逐步检查。关键词将发送到页面提示的搜索域名。选集和播放页请求遵循原规则的域名、超时、大小和重定向限制。静态目录前三步只检查本机数据。停止检测会丢弃迟到的结果，并停止后续步骤。

解析成功后可以单独点「检测媒体响应」，向所选地址发送一次 HEAD 请求，不下载正片、不跟随跳转。部分媒体服务器拒绝 HEAD，405 和 501 会显示无法判断。媒体响应和规则解析分别记录，两者都不能证明完整视频可解码。

来源列表显示本次运行中最近的检测结论、耗时、通过和失败次数、无匹配次数及最近通过时间。规则通过表示所选路径能解析到 HTTPS 地址。无匹配不计为故障。更换规则版本或回退会清除该来源的统计。诊断结果只包含状态、计数和耗时等摘要，测试不会写入搜索结果、收藏、追更或观看历史。离线调试和无痕观看不计入健康统计。没有定时检测或自动停用。

## 5. 验证与参考

运行 `flutter test --no-pub test/rules_test.dart test/rule_debug_test.dart` 检查规则解析、关联、仓库、更新、回退、停用、调试与检测行为。测试使用本地构造的 HTML、JSON 和注入的请求响应，不依赖第三方播放站点。

规则字段参考 [Kazumi XPath 文档](https://kazumi.app/docs/rules/develop-rules/)、[API 文档](https://kazumi.app/docs/rules/develop-api-rules/) 与 [KazumiRules 仓库](https://github.com/Predidit/KazumiRules)。本客户端只实现上述子集，不保证兼容所有第三方规则。

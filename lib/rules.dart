part of 'catalog.dart';

typedef ReadUrl = Future<String> Function(Uri uri);
// 调试只收集固定字段名和命中次数，不传递原始节点、关键词或地址。
typedef RuleTrace = void Function(String field, int matches);
const ruleResponseLimit = 2 * 1024 * 1024;

Future<String> readRuleUrl(Uri uri) async {
  https(uri.toString());
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  Future<String> send() async {
    final req = await client.getUrl(uri);
    req.followRedirects = false;
    final res = await req.close();
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    final bytes = <int>[];
    await for (final chunk in res) {
      if (bytes.length + chunk.length > ruleResponseLimit) {
        throw const FormatException('响应超过 2 MB');
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  try {
    return await send().timeout(const Duration(seconds: 12));
  } finally {
    client.close(force: true);
  }
}

String _substitute(
  String text,
  Map<String, String> vars, {
  bool encode = false,
}) => text.replaceAllMapped(RegExp(r'@(\w+)'), (m) {
  final value = vars[m[1]];
  if (value == null) throw FormatException('未知变量 ${m[0]}');
  if (!encode || text == m[0]) return value;
  return Uri.encodeComponent(value);
});

Uri _url(Json request, Map<String, String> vars, Uri base) {
  final address = _substitute(requiredText(request, 'url'), vars, encode: true);
  final uri = https(base.resolve(address).toString());
  final params = request['query'] as Json?;
  if (params == null || params.isEmpty) return uri;
  return uri.replace(
    queryParameters: {
      ...uri.queryParameters,
      for (final p in params.entries) p.key: _substitute('${p.value}', vars),
    },
  );
}

class CatalogRule {
  CatalogRule(this.data) {
    if (data['deprecated'] == true) throw const FormatException('规则已由作者停用');
    if (data['usePost'] == true ||
        data['antiCrawlerConfig']?['enabled'] == true) {
      throw const FormatException('不支持 POST 或需要网页验证的规则');
    }
    for (final mode in [searchMode, chapterMode]) {
      if (!{'api', 'xpath', 'css'}.contains(mode)) {
        throw FormatException('不支持 $mode 解析');
      }
    }
    for (final request in [searchRequest, chapterRequest]) {
      if ((request['method'] ?? 'GET').toString().toUpperCase() != 'GET' ||
          (request['headers'] as Map?)?.isNotEmpty == true) {
        throw const FormatException('目前仅支持无需特殊请求头的 GET 规则');
      }
      requiredText(request, 'url');
    }
    if (!jsonEncode(searchRequest).contains('@keyword')) {
      throw const FormatException('搜索请求缺少 @keyword');
    }
    final searchA = searchUri('one'), searchB = searchUri('two');
    if (searchA.origin != searchB.origin) {
      throw const FormatException('关键词不能改变搜索域名');
    }
    _validate(searchMode, searchConfig, searchPaths, ['bangumiPath']);
    _validate(chapterMode, chapterConfig, chapterPaths, optionalChapterPaths);
    if (chapterMode == 'api') {
      if ((chapterConfig['format'] ?? 'nested') != 'nested') {
        throw const FormatException('API 选集仅支持 nested');
      }
      if ((chapterConfig['episodeUrlPath'] ?? '') == '' &&
          chapterConfig['episodePage'] == null) {
        throw const FormatException('缺少剧集地址或页面模板');
      }
      for (final path in (chapterConfig['variables'] as Json? ?? {}).values) {
        JsonPath(path as String);
      }
      if (chapterConfig['episodePage'] != null) {
        requiredText(chapterConfig['episodePage'] as Json, 'url');
      }
    }
    if (data['season'] != null && (data['season'] as int) < 1) {
      throw const FormatException('季号应为正整数');
    }
    if (data['playSelector'] != null) {
      _validate('css', data, ['playSelector'], []);
    }
    // 在安装时验证固定域名，详情页仅允许请求这些来源。
    origins;
  }
  final Json data;
  late final Uri base = https(requiredText(data, 'baseURL'));
  late final String searchMode = data['searchMode'] ?? 'xpath';
  late final String chapterMode = data['chapterMode'] ?? 'xpath';
  List<String> get searchPaths => searchMode == 'api'
      ? const ['listPath', 'namePath', 'sourcePath']
      : const ['searchList', 'searchName', 'searchResult'];
  List<String> get chapterPaths => chapterMode == 'api'
      ? const ['episodesPath', 'episodeNamePath']
      : const ['chapterResult'];
  List<String> get optionalChapterPaths => chapterMode == 'api'
      ? const ['roadsPath', 'roadNamePath', 'episodeUrlPath']
      : const ['chapterRoads'];
  String get playSelector =>
      data['playSelector'] ?? 'video[src], video source[src]';
  late final Json searchConfig = searchMode == 'api'
      ? data['searchApiConfig'] as Json
      : data;
  late final Json chapterConfig = chapterMode == 'api'
      ? data['chapterApiConfig'] as Json
      : data;
  late final Json searchRequest = searchMode == 'api'
      ? searchConfig['request'] as Json
      : {'url': requiredText(data, 'searchURL')};
  late final Json chapterRequest = chapterMode == 'api'
      ? chapterConfig['request'] as Json
      : {'url': '@source'};
  late final Set<String> origins = {
    base.origin,
    searchUri('one').origin,
    if (chapterRequest['url'] != '@source')
      _url(chapterRequest, {'source': 'one'}, base).origin,
    if (searchConfig['sourceTemplate']?.toString().isNotEmpty == true)
      _url(
        {'url': searchConfig['sourceTemplate']},
        {'source': 'one'},
        base,
      ).origin,
  };
  Uri searchUri(String query) => _url(searchRequest, {'keyword': query}, base);

  void _validate(
    String mode,
    Json config,
    List<String> keys,
    List<String> optional,
  ) {
    final probe = DocumentQuery(mode, mode == 'api' ? '{}' : '<div></div>');
    for (final key in [...keys, ...optional]) {
      if (optional.contains(key) && (config[key] ?? '') == '') continue;
      final path = requiredText(config, key);
      try {
        probe.select(probe.root, path);
      } catch (_) {
        throw FormatException('$key 选择器无效或不支持');
      }
    }
  }

  Uri _allowed(Uri uri) {
    if (!origins.contains(uri.origin)) {
      throw const FormatException('规则未声明该页面域名');
    }
    return https(uri.toString());
  }

  Future<List<Binding>> search(
    Source source,
    String query,
    ReadUrl read, {
    RuleTrace? trace,
  }) async {
    final uri = _allowed(searchUri(query));
    final doc = DocumentQuery(searchMode, await read(uri));
    final api = searchMode == 'api';
    final rows = doc.select(
      doc.root,
      searchConfig[api ? 'listPath' : 'searchList'],
    );
    trace?.call(api ? 'listPath' : 'searchList', rows.length);
    final found = <String, Binding>{};
    for (final row in rows.take(100)) {
      final title = doc.field(
        row,
        searchConfig[api ? 'namePath' : 'searchName'],
      );
      final value = doc.field(
        row,
        searchConfig[api ? 'sourcePath' : 'searchResult'],
        attribute: api ? null : 'href',
      );
      trace?.call(api ? 'namePath' : 'searchName', title.isEmpty ? 0 : 1);
      trace?.call(api ? 'sourcePath' : 'searchResult', value.isEmpty ? 0 : 1);
      if (title.isEmpty || value.isEmpty) continue;
      final template = searchConfig['sourceTemplate'] as String?;
      final ref = template != null && template.isNotEmpty
          ? _url({'url': template}, {'source': value}, base).toString()
          : api
          ? value
          : uri.resolve(value).toString();
      final path = searchConfig['bangumiPath'] as String?;
      final bgm = path == null || path.isEmpty
          ? null
          : int.tryParse(
              doc.field(row, path, attribute: api ? null : 'data-bangumi'),
            );
      final work = bgm != null && bgm > 0
          ? 'bgm:$bgm'
          : jsonEncode([source.id, ref]);
      found[work] = Binding({
        'source': source.id,
        'sourceName': source.name,
        'key': jsonEncode(['entry', source.id, ref]),
        'work': work,
        'title': title,
        'ref': ref,
        'season': data['season'] ?? 1,
        'kind': 'entry',
        'number': 0,
        'cut': '',
      });
    }
    return found.values.toList();
  }

  Future<List<Binding>> chapters(
    Source source,
    Binding entry,
    ReadUrl read, {
    RuleTrace? trace,
  }) async {
    final ref = entry.data['ref'] as String;
    final uri = _allowed(_url(chapterRequest, {'source': ref}, base));
    final doc = DocumentQuery(chapterMode, await read(uri));
    final api = chapterMode == 'api';
    final roadPath =
        chapterConfig[api ? 'roadsPath' : 'chapterRoads'] as String?;
    final roads = doc.select(doc.root, roadPath ?? '');
    if (roadPath != null && roadPath.isNotEmpty) {
      trace?.call(api ? 'roadsPath' : 'chapterRoads', roads.length);
    }
    final variables = <String, String>{'source': ref};
    if (api) {
      for (final v in (chapterConfig['variables'] as Json? ?? {}).entries) {
        variables[v.key] = doc.field(doc.root, v.value);
      }
    }
    final lines = <String, Binding>{};
    for (final (i, road) in roads.take(40).indexed) {
      final roadName = api && chapterConfig['roadNamePath'] != null
          ? doc.field(road, chapterConfig['roadNamePath'])
          : '';
      final episodes = doc.select(
        road,
        chapterConfig[api ? 'episodesPath' : 'chapterResult'],
      );
      trace?.call(api ? 'episodesPath' : 'chapterResult', episodes.length);
      for (final (j, ep) in episodes.indexed) {
        final raw = doc.field(ep, api ? chapterConfig['episodeNamePath'] : '.');
        trace?.call(api ? 'episodeNamePath' : '文本', raw.isEmpty ? 0 : 1);
        if (raw.isEmpty) continue;
        final path = api ? chapterConfig['episodeUrlPath'] as String? : '.';
        final link = path == null || path.isEmpty
            ? ''
            : doc.field(ep, path, attribute: api ? null : 'href');
        final page = api ? chapterConfig['episodePage'] as Json? : null;
        if (path != null && path.isNotEmpty) {
          trace?.call(api ? 'episodeUrlPath' : 'href', link.isEmpty ? 0 : 1);
        }
        if (page == null && (link.isEmpty || link.startsWith('#'))) continue;
        final target = page == null
            ? uri.resolve(link)
            : _url(page, {
                ...variables,
                'episodeUrl': link,
                'roadIndex': '$i',
                'episodeIndex': '$j',
                'roadNumber': '${i + 1}',
                'episodeNumber': '${j + 1}',
              }, base);
        if (target.scheme != 'https' ||
            target.host.isEmpty ||
            target.userInfo.isNotEmpty) {
          continue;
        }
        final match = RegExp(
          r'^(?:(SP|OVA|特别篇)\s*|第\s*)?0*(\d+)\s*(?:集|话|話)?$',
          caseSensitive: false,
        ).firstMatch(raw);
        final number = int.tryParse(match?[2] ?? '') ?? 0;
        final row = Binding.fromRule(source.id, source.name, {
          'series': ref,
          'id': jsonEncode([roadName.isEmpty ? i : roadName, raw]),
          'title': entry.title,
          'raw': raw,
          'episode': number,
          'season': entry.season,
          'kind': number == 0
              ? 'unknown'
              : match?[1] != null
              ? 'special'
              : 'regular',
          'url': target.toString(),
          'cut': data['cut'] ?? '',
        });
        row.data['work'] = entry.work;
        row.data['road'] = roadName.isEmpty ? '线路 ${i + 1}' : roadName;
        row.data['ref'] = ref;
        if (entry.data['manualKey'] != null) {
          row.data['manualKey'] = entry.data['manualKey'];
        }
        lines[row.key] = row;
        if (lines.length > 4096) throw const FormatException('分集过多');
      }
    }
    if (lines.isEmpty) throw const FormatException('选集规则未找到有效的 HTTPS 分集');
    return lines.values.toList();
  }

  Future<String> resolve(Binding line, ReadUrl read, {RuleTrace? trace}) async {
    final uri = https(line.url);
    if (RegExp(
          r'\.(mp4|m3u8|webm|mkv|m4v|mpd|ts)$',
          caseSensitive: false,
        ).hasMatch(uri.path) ||
        data['directMedia'] == true) {
      return line.url;
    }
    final doc = DocumentQuery('css', await read(_allowed(uri)));
    final src = doc.field(doc.root, playSelector, attribute: 'src');
    trace?.call('playSelector', src.isEmpty ? 0 : 1);
    if (src.isEmpty) throw const FormatException('播放页无静态视频，暂不支持动态播放器');
    return https(uri.resolve(src).toString()).toString();
  }
}

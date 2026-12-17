part of 'catalog.dart';

// 调试只收集固定字段名和命中次数，不传递原始节点、关键词或地址。
typedef RuleTrace = void Function(String field, int matches);

typedef _Chapter = ({
  int road,
  int episode,
  String name,
  String title,
  String link,
});

/// 只在播放失败时供用户手动选择。诊断和历史记录不会保存页面内容。
class UnresolvedVideoPage extends FormatException {
  UnresolvedVideoPage._(this.rule, this.uri, this.html)
    : super('播放页未匹配到视频或播放器配置');
  final CatalogRule rule;
  final Uri uri;
  final String html;

  String media(String value) {
    if (value.length > 8192 ||
        value.trim().isEmpty ||
        value.contains(RegExp(r'[\x00-\x1f]'))) {
      throw const FormatException('网页没有提供有效的视频地址');
    }
    final target = rule._mediaAddress(uri, value.trim());
    if (target.origin != uri.origin) {
      throw const FormatException('网页解析仅接受与播放页同源的 HTTPS 视频');
    }
    return target.toString();
  }
}

class CatalogRule {
  CatalogRule(this.data) {
    if (data['deprecated'] == true) throw const FormatException('规则已由作者停用');
    if (data['antiCrawlerConfig']?['enabled'] == true) {
      throw const FormatException('暂不支持需要网页验证的规则');
    }
    for (final mode in [searchMode, chapterMode]) {
      if (!{'api', 'xpath', 'css'}.contains(mode)) {
        throw FormatException('不支持 $mode 解析');
      }
    }
    final a = prepareSearch('one'), b = prepareSearch('two');
    if (a.uri.origin != b.uri.origin) {
      throw const FormatException('关键词不能改变搜索域名');
    }
    if (a.uri.removeFragment() == b.uri.removeFragment() && a.body == b.body) {
      throw const FormatException('搜索请求缺少 @keyword');
    }
    if (prepareChapters('one').uri.origin !=
        prepareChapters('two').uri.origin) {
      throw const FormatException('条目标识不能改变选集域名');
    }
    _validate(searchMode, searchConfig, searchPaths, ['bangumiPath']);
    _validate(chapterMode, chapterConfig, chapterPaths, optionalChapterPaths);
    if (chapterMode == 'api') {
      if (delimited) {
        final separators = {roadSeparator, episodeSeparator, fieldSeparator};
        if (separators.length != 3 || separators.any((v) => v.isEmpty)) {
          throw const FormatException('分隔符必须非空且互不相同');
        }
      } else if ((chapterConfig['format'] ?? 'nested') != 'nested') {
        throw const FormatException('不支持的 API 分集格式');
      } else if ((chapterConfig['episodeUrlPath'] ?? '') == '' &&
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
    if (data['playAttribute'] != null) {
      requiredText(data, 'playSelector');
      if (!RegExp(r'^(?:src|href|content|data-[\w-]+)$')
          .hasMatch(requiredText(data, 'playAttribute'))) {
        throw const FormatException('播放属性仅支持 src、href、content 或 data-*');
      }
    }
    if (playJsonPath != null) {
      requiredText(data, 'playSelector');
      JsonPath(requiredText(data, 'playJsonPath'));
    }
    if (playApi case final config?) {
      if (data['directMedia'] == true ||
          pageBeforeApi && config['request'] != null) {
        throw const FormatException('请单独选择直链、固定接口或从播放页读取接口');
      }
      JsonPath(requiredText(config, 'urlPath'));
      if (preparePlay('one', 'one').uri.origin !=
          preparePlay('two', 'two').uri.origin) {
        throw const FormatException('变量不能改变播放接口域名');
      }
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
  bool get delimited =>
      chapterMode == 'api' && chapterConfig['format'] == 'delimited';
  String get roadSeparator => chapterConfig['roadSeparator'] ?? r'$$$';
  String get episodeSeparator => chapterConfig['episodeSeparator'] ?? '#';
  String get fieldSeparator => chapterConfig['fieldSeparator'] ?? r'$';

  List<String> get chapterPaths => delimited
      ? const ['roadEpisodesPath']
      : chapterMode == 'api'
      ? const ['episodesPath', 'episodeNamePath']
      : const ['chapterResult'];
  List<String> get optionalChapterPaths => delimited
      ? const ['roadNamesPath']
      : chapterMode == 'api'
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
  Json? get playApi => data['playApiConfig'] as Json?;
  bool get offersWebView =>
      playApi == null &&
      data['directMedia'] != true &&
      data['playSelector'] == null &&
      (data['useWebview'] == null || data['useWebview'] == true);
  bool get pageBeforeApi => playApi != null && data['playSelector'] != null;
  String? get playJsonPath => (data['playJsonPath'] as String?)?.trim();
  String? get playAttribute =>
      (data['playAttribute'] as String?)?.trim() ??
      (playJsonPath == null ? 'src' : null);

  RuleRequest prepareSearch(String keyword) => RuleRequest._prepare(
    searchMode == 'api'
        ? searchConfig['request'] as Json
        : {'url': requiredText(data, 'searchURL')},
    {'keyword': keyword},
    base,
    postQuery: searchMode != 'api' && data['usePost'] == true,
  );

  RuleRequest prepareChapters(String source) => RuleRequest._prepare(
    chapterMode == 'api'
        ? chapterConfig['request'] as Json
        : {'url': '@source'},
    {'source': source},
    base,
  );

  RuleRequest preparePlay(String episodeUrl, String source) =>
      RuleRequest._prepare(
        playApi?['request'] as Json? ?? {'url': '@episodeUrl'},
        {'episodeUrl': episodeUrl, 'source': source},
        base,
      );

  late final Set<String> origins = {
    base.origin,
    prepareSearch('one').uri.origin,
    prepareChapters('one').uri.origin,
    if (playApi != null) preparePlay('one', 'one').uri.origin,
    if (searchConfig['sourceTemplate']?.toString().isNotEmpty == true)
      _url(
        {'url': searchConfig['sourceTemplate']},
        {'source': 'one'},
        base,
      ).origin,
    if (chapterMode == 'api')
      if (chapterConfig['episodePage'] case final Json page)
        _url(page, {
          for (final name in (chapterConfig['variables'] as Json? ?? {}).keys)
            name: 'one',
          for (final name in [
            'source',
            'episodeUrl',
            'roadIndex',
            'roadNumber',
            'episodeIndex',
            'episodeNumber',
          ])
            name: '1',
        }, base).origin,
  };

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

  RuleRequest _allowed(RuleRequest request) {
    if (!origins.contains(request.uri.origin)) {
      throw const FormatException('规则未声明该页面域名');
    }
    return request;
  }

  Future<List<Binding>> search(
    Source source,
    String query,
    ReadRule read, {
    RuleTrace? trace,
  }) async {
    final request = _allowed(prepareSearch(query));
    final uri = request.uri;
    final doc = DocumentQuery(searchMode, await read(request));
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

  // 按原始下标套用页面模板，即使中间有空线路或损坏的条目也不挪动集序。
  Iterable<_Chapter> _delimitedChapters(
    DocumentQuery doc,
    RuleTrace? trace,
  ) sync* {
    final namesPath = chapterConfig['roadNamesPath'] as String? ?? '';
    final names = namesPath.isEmpty
        ? <String>[]
        : _parts(
            doc.field(doc.root, namesPath),
            roadSeparator,
          ).take(40).toList();
    final body = doc.field(doc.root, chapterConfig['roadEpisodesPath']);
    if (namesPath.isNotEmpty) {
      trace?.call(
        'roadNamesPath',
        names.where((n) => n.trim().isNotEmpty).length,
      );
    }
    trace?.call('roadEpisodesPath', body.isEmpty ? 0 : 1);
    var count = 0;
    for (final (i, group) in _parts(body, roadSeparator).take(40).indexed) {
      if (group.isEmpty) continue;
      final name = i < names.length ? names[i].trim() : '';
      for (final (j, entry) in _parts(group, episodeSeparator).indexed) {
        if (++count > 4096) throw const FormatException('分集过多');
        final cut = entry.indexOf(fieldSeparator);
        if (cut < 0) continue;
        final title = entry.substring(0, cut).trim();
        final link = entry.substring(cut + fieldSeparator.length).trim();
        if (link.isEmpty && chapterConfig['episodePage'] == null) continue;
        yield (
          road: i,
          episode: j,
          name: name,
          title: title.isEmpty ? '未命名条目 ${j + 1}' : title,
          link: link,
        );
      }
    }
  }

  Iterable<String> _parts(String input, String separator) sync* {
    var from = 0;
    for (final match in separator.allMatches(input)) {
      yield input.substring(from, match.start);
      from = match.end;
    }
    yield input.substring(from);
  }

  Iterable<_Chapter> _chapters(DocumentQuery doc, RuleTrace? trace) sync* {
    if (delimited) {
      yield* _delimitedChapters(doc, trace);
      return;
    }
    final api = chapterMode == 'api';
    final roadPath =
        chapterConfig[api ? 'roadsPath' : 'chapterRoads'] as String?;
    final roads = doc.select(doc.root, roadPath ?? '');
    if (roadPath != null && roadPath.isNotEmpty) {
      trace?.call(api ? 'roadsPath' : 'chapterRoads', roads.length);
    }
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
        if (path != null && path.isNotEmpty) {
          trace?.call(api ? 'episodeUrlPath' : 'href', link.isEmpty ? 0 : 1);
        }
        yield (road: i, episode: j, name: roadName, title: raw, link: link);
      }
    }
  }

  Future<List<Binding>> chapters(
    Source source,
    Binding entry,
    ReadRule read, {
    RuleTrace? trace,
  }) async {
    final ref = entry.data['ref'] as String;
    final request = _allowed(prepareChapters(ref));
    final uri = request.uri;
    final doc = DocumentQuery(chapterMode, await read(request));
    final api = chapterMode == 'api';
    final variables = <String, String>{'source': ref};
    if (api) {
      for (final v in (chapterConfig['variables'] as Json? ?? {}).entries) {
        variables[v.key] = doc.field(doc.root, v.value);
      }
    }
    final lines = <String, Binding>{};
    final page = api ? chapterConfig['episodePage'] as Json? : null;
    for (final chapter in _chapters(doc, trace)) {
      final (road: i, episode: j, name: roadName, title: raw, :link) = chapter;
      final Uri target;
      if (page == null) {
        if (link.isEmpty || link.startsWith('#')) continue;
        final address = Uri.tryParse(link);
        if (address == null) continue;
        target = uri.resolveUri(address);
      } else {
        target = _url(page, {
          ...variables,
          'episodeUrl': link,
          'roadIndex': '$i',
          'episodeIndex': '$j',
          'roadNumber': '${i + 1}',
          'episodeNumber': '${j + 1}',
        }, base);
      }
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
        'id': jsonEncode([
          if (delimited) i,
          roadName.isEmpty ? i : roadName,
          raw,
        ]),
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
    if (lines.isEmpty) throw const FormatException('选集规则未找到有效的 HTTPS 分集');
    return lines.values.toList();
  }

  Future<String> resolve(
    Binding line,
    ReadRule read, {
    RuleTrace? trace,
  }) async {
    final uri = https(line.url);
    if (RegExp(
          r'\.(mp4|m3u8|webm|mkv|m4v|mpd|ts)$',
          caseSensitive: false,
        ).hasMatch(uri.path) ||
        data['directMedia'] == true) {
      return line.url;
    }
    final config = playApi;
    if (config == null || pageBeforeApi) {
      final body = await read(_allowed(RuleRequest.get(uri)));
      final target = _pageTarget(uri, body, trace);
      if (config == null) return target.toString();
      if (target.origin != uri.origin) {
        throw const FormatException('播放页提供的接口必须与页面同源');
      }
      return _resolveApi(RuleRequest.get(target), read, trace);
    }
    return _resolveApi(
      preparePlay(line.url, line.data['ref'] ?? ''),
      read,
      trace,
    );
  }

  Future<String> _resolveApi(
    RuleRequest request,
    ReadRule read,
    RuleTrace? trace,
  ) async {
    final body = await read(_allowed(request));
    final src = _mediaField(
      body,
      requiredText(playApi!, 'urlPath'),
      'urlPath',
      trace,
    );
    return _mediaAddress(request.uri, src).toString();
  }

  Uri _pageTarget(Uri uri, String body, RuleTrace? trace) {
    final doc = DocumentQuery('css', body);
    String first(String selector, String? attribute) {
      for (final node in doc.select(doc.root, selector)) {
        final value = doc.field(node, '.', attribute: attribute);
        if (value.isNotEmpty) return value;
      }
      return '';
    }

    var value = first(playSelector, playAttribute);
    if (value.isEmpty && data['playSelector'] == null) {
      value = first('video[data-src], video source[data-src]', 'data-src');
    }
    trace?.call('playSelector', value.isEmpty ? 0 : 1);
    if (value.isEmpty) {
      if (offersWebView &&
          doc.select(doc.root, 'script:not([src])').any((node) {
            final type = doc.field(node, '.', attribute: 'type').toLowerCase();
            return const {
                  '',
                  'module',
                  'text/javascript',
                  'application/javascript',
                }.contains(type) &&
                doc.field(node, '.').isNotEmpty;
          })) {
        throw UnresolvedVideoPage._(this, uri, body);
      }
      throw const FormatException('播放页未匹配到视频或播放器配置');
    }
    if (playJsonPath case final path?) {
      // 仅剥离单条变量赋值的外壳。剩余内容必须是完整的 JSON，不执行脚本。
      final prefix = RegExp(
        r'^(?:(?:var|let|const)\s+|window\.)[a-zA-Z_$][\w$]*\s*=\s*(?=\{|\[)',
      ).firstMatch(value);
      if (prefix != null) {
        value = value.substring(prefix.end);
        if (value.endsWith(';')) value = value.substring(0, value.length - 1);
      }
      value = _mediaField(value, path, 'playJsonPath', trace);
    }
    return _mediaAddress(uri, value);
  }

  String _mediaField(String body, String path, String field, RuleTrace? trace) {
    final Object? json;
    try {
      json = jsonDecode(body);
    } on FormatException {
      throw const FormatException('播放器配置不是有效的 JSON');
    }
    final urls = JsonPath(path)
        .select(json)
        .whereType<String>()
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    final src = urls.firstOrNull;
    trace?.call(field, src == null ? 0 : 1);
    if (src == null) throw const FormatException('播放器配置未匹配到媒体地址');
    return src;
  }

  Uri _mediaAddress(Uri base, String src) {
    final target = Uri.tryParse(src);
    final resolved = target == null ? null : base.resolveUri(target);
    if (resolved == null ||
        src.startsWith('#') ||
        resolved.removeFragment() == base.removeFragment()) {
      throw const FormatException('播放地址无效或指向原页面');
    }
    return https(resolved.toString());
  }
}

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
  UnresolvedVideoPage._(
    this.rule,
    this.uri,
    this.html, {
    this.frameSelector,
    this.frame,
  }) : super('播放页未匹配到视频或播放器配置');
  final CatalogRule rule;
  final Uri uri;
  final String html;
  final String? frameSelector;
  final Uri? frame;
  bool get needsFrame => frame != null || frameSelector != null;

  Future<String> resolveFrame(String value, ReadRule read) async {
    if (!needsFrame) throw const FormatException('此页面未授权读取内嵌播放器');
    final child = frame ?? rule._frameAddress(uri, value);
    return rule._resolveFrame(child, read);
  }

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

bool isMediaDomain(Uri uri) =>
    uri.scheme == 'https' &&
    uri.port == 443 &&
    uri.host.length <= 253 &&
    !uri.host.endsWith('.local') &&
    !uri.host.endsWith('.localhost') &&
    RegExp(r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$')
        .hasMatch(uri.host);

class CatalogRule {
  CatalogRule(this.data) {
    if (data['deprecated'] == true) throw const FormatException('规则已由作者停用');
    if (data.containsKey('preferSitePlayer') &&
        data['preferSitePlayer'] is! bool) {
      throw const FormatException('preferSitePlayer 需要布尔值');
    }
    if (data.containsKey('siteMediaOrigin')) {
      final raw = requiredText(data, 'siteMediaOrigin');
      final origin = https(raw);
      if (data['directMedia'] == true ||
          playApi != null ||
          !isMediaDomain(origin) ||
          !{origin.origin, '${origin.origin}/'}.contains(raw.toLowerCase())) {
        throw const FormatException('siteMediaOrigin 仅接受静态播放页的固定 HTTPS 媒体域名');
      }
      siteMediaOrigin = origin.origin;
    } else {
      siteMediaOrigin = null;
    }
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
    if (data['playFrameSelector'] != null) {
      if (data['directMedia'] == true || playApi != null) {
        throw const FormatException('内嵌播放器不能与仅直链或播放接口同时使用');
      }
      _validate('css', data, ['playFrameSelector'], []);
    }
    if (data['playFrameOrigin'] != null) {
      final raw = requiredText(data, 'playFrameOrigin');
      final origin = https(raw);
      if (frameSelector == null ||
          origin.hasQuery ||
          origin.hasFragment ||
          !const {'', '/'}.contains(origin.path) ||
          !RegExp(r'^[a-zA-Z0-9.-]+$').hasMatch(origin.host) ||
          !{origin.origin, '${origin.origin}/'}.contains(raw.toLowerCase())) {
        throw const FormatException(
          'playFrameOrigin 需配合 iframe 选择器，且仅填写固定 HTTPS 域名',
        );
      }
      frameOrigin = origin.origin;
    } else {
      frameOrigin = null;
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
  String? get frameSelector => (data['playFrameSelector'] as String?)?.trim();
  // 单独约束内嵌页，不能扩大搜索、选集或普通播放页的访问范围。
  late final String? frameOrigin;
  // 仅限媒体地址，不加入页面请求的 origins。
  late final String? siteMediaOrigin;
  bool get dynamicMedia =>
      data['preferSitePlayer'] == true &&
      offersWebView &&
      frameSelector == null;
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
        'displaySeason': ?data['season'],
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
    final displaySeason = data['season'] ?? entry.displaySeason;
    final page = api ? chapterConfig['episodePage'] as Json? : null;
    final chapters = _chapters(doc, trace).toList();
    final roadCounts = <int, int>{};
    for (final c in chapters) {
      roadCounts[c.road] = (roadCounts[c.road] ?? 0) + 1;
    }
    for (final chapter in chapters) {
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
      final cleanRaw = raw
          .replaceAll(RegExp(r'[\(（\[【][^\)）\]】]*[\)）\]】]'), '')
          .trim();
      final match = RegExp(
        r'^(?:(SP|OVA|OAD|特别篇|番外)\s*|第\s*|EP?\s*)?0*(\d+)\s*(?:集|话|話|期)?$',
        caseSensitive: false,
      ).firstMatch(cleanRaw);
      var number = int.tryParse(match?[2] ?? '') ?? 0;
      var kind = number == 0
          ? 'unknown'
          : match?[1] != null
          ? 'special'
          : 'regular';
      if (number == 0 &&
          roadCounts[i] == 1 &&
          RegExp(
            r'^(?:HD|BD|TC|TS|4K|1080P|720P|正片|超清|高清|蓝光|抢先版?|国语|粤语|中字|原声|无删减|全集|完整版)(?:[\s\-·_]*(?:HD|BD|中字|国语|粤语|高清|超清|蓝光|版))?$',
            caseSensitive: false,
          ).hasMatch(cleanRaw)) {
        number = 1;
        kind = 'regular';
      }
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
        'kind': kind,
        'url': target.toString(),
        'cut': data['cut'] ?? '',
      });
      row.data['work'] = entry.work;
      row.data['displaySeason'] = displaySeason;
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

  static bool isMedia(Uri uri) => RegExp(
    r'\.(mp4|m3u8|webm|mkv|m4v|mpd|ts)$',
    caseSensitive: false,
  ).hasMatch(uri.path);

  Future<String> resolve(
    Binding line,
    ReadRule read, {
    RuleTrace? trace,
  }) async {
    final uri = https(line.url);
    if (isMedia(uri) || data['directMedia'] == true) {
      return line.url;
    }
    final config = playApi;
    if (config == null || pageBeforeApi) {
      final body = await read(_allowed(RuleRequest.get(uri)));
      final doc = DocumentQuery('css', body);
      if (frameSelector case final selector?) {
        final frames = _frames(doc, selector);
        trace?.call('playFrameSelector', frames.length);
        final frame = frames.firstOrNull;
        if (frame?.attributes['srcdoc'] case final inner?) {
          return _innerTarget(uri, inner, trace);
        }
        final path = frame == null ? '' : _framePath(frame);
        if (path.isEmpty) {
          if (offersWebView && frameOrigin == null && _hasScript(doc)) {
            throw UnresolvedVideoPage._(
              this,
              uri,
              body,
              frameSelector: selector,
            );
          }
          throw const FormatException('未匹配内嵌播放器，请检查 playFrameSelector');
        }
        return _resolveFrame(_frameAddress(uri, path), read, trace: trace);
      }
      final target = _pageTarget(uri, body, doc, trace, suggestFrame: true);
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

  List<dom.Element> _frames(DocumentQuery doc, String selector) => doc
      .select(doc.root, selector)
      .whereType<dom.Element>()
      .where((e) => e.localName == 'iframe')
      .toList();

  String _framePath(dom.Element frame) {
    final src = frame.attributes['src']?.trim() ?? '';
    return src.isEmpty || src == 'about:blank'
        ? frame.attributes['data-src']?.trim() ?? ''
        : src;
  }

  Uri _frameAddress(Uri parent, String value) {
    if (value.length > 8192 ||
        value.trim().isEmpty ||
        value.contains(RegExp(r'[\x00-\x1f]'))) {
      throw const FormatException('内嵌播放器地址无效');
    }
    final child = _mediaAddress(parent, value.trim());
    if (child.origin != (frameOrigin ?? parent.origin)) {
      throw const FormatException('内嵌播放器与允许的来源不符');
    }
    return child;
  }

  Future<String> _resolveFrame(
    Uri child,
    ReadRule read, {
    RuleTrace? trace,
  }) async {
    final req = RuleRequest.get(child);
    if (child.origin != frameOrigin) _allowed(req);
    if (isMedia(child)) return child.toString();
    return _innerTarget(child, await read(req), trace);
  }

  // 内层只解析媒体，不能递归请求 iframe 或触发其他接口。
  String _innerTarget(Uri uri, String body, RuleTrace? trace) =>
      _pageTarget(uri, body, DocumentQuery('css', body), trace).toString();

  bool _hasScript(DocumentQuery doc) =>
      doc.select(doc.root, 'script:not([src])').any((node) {
        final type = doc.field(node, '.', attribute: 'type').toLowerCase();
        return const {
              '',
              'module',
              'text/javascript',
              'application/javascript',
            }.contains(type) &&
            doc.field(node, '.').isNotEmpty;
      });

  Uri _pageTarget(
    Uri uri,
    String body,
    DocumentQuery doc,
    RuleTrace? trace, {
    bool suggestFrame = false,
  }) {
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
      if (value.isEmpty && dynamicMedia) {
        value = _playerConfig(uri, doc) ?? '';
      }
    }
    trace?.call('playSelector', value.isEmpty ? 0 : 1);
    if (value.isEmpty) {
      if (offersWebView && suggestFrame) {
        final frames = _frames(doc, 'iframe');
        if (frames.length == 1) {
          final frame = frames.single;
          if (frame.attributes['srcdoc'] case final inner?) {
            return Uri.parse(_innerTarget(uri, inner, trace));
          }
          final path = _framePath(frame);
          if (path.isNotEmpty) {
            Uri? child;
            try {
              child = _frameAddress(uri, path);
            } on FormatException {
              // 非同源框架不加载，仍可尝试外层页面的内联脚本。
            }
            if (child != null) {
              throw UnresolvedVideoPage._(this, uri, body, frame: child);
            }
          }
        }
      }
      if (offersWebView && _hasScript(doc)) {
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

  // 仅识别当前播放器的明文配置，不执行脚本，也不读取预告和下一集地址。
  String? _playerConfig(Uri page, DocumentQuery doc) {
    final urls = <String>{};
    final assignment = RegExp(
      r'^(?:(?:var|let|const)\s+|window\.)?player_aaaa\s*=\s*(\{.*\})\s*;?$',
      dotAll: true,
    );
    for (final node in doc.select(doc.root, 'script:not([src])')) {
      final text = doc.field(node, '.').trim();
      if (text.length > 65536) continue;
      final match = assignment.firstMatch(text);
      if (match == null) continue;
      try {
        final config = jsonDecode(match[1]!);
        if (config is! Json ||
            !const {null, 0, '0'}.contains(config['encrypt']) ||
            config['url'] is! String) {
          continue;
        }
        final target = _mediaAddress(page, config['url']);
        if ((target.origin == page.origin ||
                target.origin == siteMediaOrigin) &&
            !target.hasQuery &&
            !target.hasFragment &&
            RegExp(
              r'\.(mp4|m3u8|webm|m4v)$',
              caseSensitive: false,
            ).hasMatch(target.path)) {
          urls.add(target.toString());
        }
      } on FormatException {
        // 非 JSON 赋值继续走原有解析流程。
      }
    }
    return urls.length == 1 ? urls.single : null;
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

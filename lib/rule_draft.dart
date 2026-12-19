import 'dart:convert';
import 'dart:io';

import 'catalog.dart';

const ruleJson = JsonEncoder.withIndent('  ');

/// 只记录动过的字段，允许在切换分区时保留尚未写完的请求体。
class RuleDraft {
  RuleDraft(this._original);

  final Json _original;
  final _changes = <String, Object>{};

  bool get unchanged => _changes.isEmpty;
  bool get native =>
      !_original.containsKey('searchURL') &&
      !_original.containsKey('searchApiConfig') &&
      (_original.containsKey('id') ||
          _original['version'] == 1 ||
          _original.containsKey('items') ||
          _original.containsKey('search'));

  Object? value(String path) {
    if (_changes.containsKey(path)) return _changes[path];
    Object? node = _original;
    for (final key in path.split('.')) {
      if (node is! Json) return null;
      node = node[key];
    }
    return node;
  }

  String text(String path) {
    final v = value(path);
    if (v == null) return '';
    if (_jsonFields.contains(path.split('.').last) &&
        !_changes.containsKey(path)) {
      return ruleJson.convert(v);
    }
    return v.toString();
  }

  void set(String path, Object value) => _changes[path] = value;

  String get playback {
    if (_changes['@playback'] case final String mode) return mode;
    if (_original['directMedia'] == true) return 'direct';
    if (_original['playApiConfig'] == null) return 'page';
    return _original['playSelector'] == null ? 'api' : 'pageApi';
  }

  static const _jsonFields = {'headers', 'query', 'body', 'variables', 'items'};

  Object? _decode(String path, Object input) {
    if (input is! String) return input;
    final key = path.split('.').last;
    if (input.isEmpty) return null;
    if (path == 'season') {
      final n = int.tryParse(input);
      if (n == null || n < 1) throw const FormatException('基础信息 · 季号应为正整数');
      return n;
    }
    if (!_jsonFields.contains(key)) return input;
    try {
      final parsed = jsonDecode(input);
      if (key == 'items' && parsed is! List ||
          key != 'items' && key != 'body' && parsed is! Json ||
          parsed == null) {
        throw const FormatException();
      }
      return parsed;
    } on FormatException {
      final kind = key == 'items'
          ? '数组'
          : key == 'body'
          ? '值'
          : '对象';
      throw FormatException('请检查 $path 的 JSON$kind');
    }
  }

  // 切换模式时先保留原输入，输出时才移除明确停用的配置。
  Set<String> _unused() {
    final skip = <String>{};
    if (_changes.containsKey('searchMode')) {
      if (value('searchMode') == 'api') {
        skip.addAll([
          'searchURL',
          'usePost',
          'searchList',
          'searchName',
          'searchResult',
          'sourceTemplate',
          'bangumiPath',
        ]);
      } else {
        skip.add('searchApiConfig');
      }
    }
    if (_changes.containsKey('chapterMode')) {
      if (value('chapterMode') == 'api') {
        skip.addAll(['chapterRoads', 'chapterResult']);
      } else {
        skip.add('chapterApiConfig');
      }
    }
    if (_changes.containsKey('@playback')) {
      if (playback != 'page') {
        skip.addAll([
          'playFrameSelector',
          'playFrameOrigin',
          'siteMediaOrigin',
          'preferSitePlayer',
        ]);
      }
      if (playback == 'page' || playback == 'direct') skip.add('playApiConfig');
      if (playback == 'pageApi') skip.add('playApiConfig.request');
      if (playback == 'api' || playback == 'direct') {
        skip.addAll(['playSelector', 'playAttribute', 'playJsonPath']);
      }
      if (playback != 'direct') skip.add('directMedia');
    }
    for (final section in [
      'searchApiConfig',
      'chapterApiConfig',
      'playApiConfig',
    ]) {
      final request = '$section.request';
      if (_changes['$request.method'] == 'GET') {
        skip.addAll(['$request.bodyType', '$request.body']);
      } else if (_changes['$request.bodyType'] == 'none') {
        skip.add('$request.body');
      }
    }
    return skip;
  }

  Json build() {
    final data = jsonDecode(jsonEncode(_original)) as Json;
    final skip = _unused();
    void write(String path, Object? v) {
      final parts = path.split('.');
      var node = data;
      for (final key in parts.take(parts.length - 1)) {
        if (node[key] == null && v == null) return;
        if (node[key] != null && node[key] is! Json) {
          if (v == null) return;
          throw FormatException('$key 需要 JSON 对象，请在 JSON 中修正');
        }
        node = node[key] ??= <String, dynamic>{};
      }
      if (v == null) {
        node.remove(parts.last);
      } else {
        node[parts.last] = v;
      }
    }

    for (final path in skip) {
      write(path, null);
    }
    for (final MapEntry(key: path, value: input) in _changes.entries) {
      if (path == '@playback' ||
          skip.any((p) => path == p || path.startsWith('$p.'))) {
        continue;
      }
      write(path, _decode(path, input));
    }
    final chapters = data['chapterApiConfig'];
    if (_changes['chapterApiConfig.episodePage.url'] == '' &&
        chapters is Json) {
      final page = chapters['episodePage'];
      if (page is Json && page.isEmpty) chapters.remove('episodePage');
    }
    if (_changes['@playback'] == 'direct') data['directMedia'] = true;
    if (playback == 'pageApi' && data['playSelector'] == null) {
      throw const FormatException('播放解析 · 从页面提取接口需要填写 playSelector');
    }
    if (_changes.containsKey('@playback') &&
        (playback == 'api' || playback == 'pageApi')) {
      final api = data['playApiConfig'];
      if (api is! Json || api['urlPath'] == null) {
        throw const FormatException('播放解析 · 请填写媒体地址路径 urlPath');
      }
      final request = api['request'];
      if (playback == 'api' && (request is! Json || request['url'] == null)) {
        throw const FormatException('播放解析 · 请填写固定接口地址');
      }
    }
    if (!native &&
        !data.containsKey('searchApiConfig') &&
        !data.containsKey('searchURL')) {
      data['searchURL'] = '';
    }
    return data;
  }
}

/// 只输出固定的风险类别，不在确认框中展示字段值、URL 或自定义字段名。
Set<String> ruleShareWarnings(Json data) {
  final warnings = <String>{};
  final sensitive = RegExp(
    r'(token|password|passwd|secret|authorization|credential|cookie|signature|apikey|accesskey|session|^key$|^sign$|^sig$|^auth$|^pwd$|^expires?$)',
  );
  void checkKey(String key) {
    if (sensitive.hasMatch(
      key.toLowerCase().replaceAll(RegExp('[^a-z]'), ''),
    )) {
      warnings.add('凭据或签名参数');
    }
  }

  void inspect(Object? value) {
    if (value is Json) {
      for (final e in value.entries) {
        checkKey(e.key);
        inspect(e.value);
      }
    } else if (value is List) {
      value.forEach(inspect);
    } else if (value is String) {
      final uri = Uri.tryParse(value);
      if (uri == null) return;
      if (uri.userInfo.isNotEmpty) warnings.add('地址中的账号信息');
      if (uri.hasQuery || uri.hasFragment) {
        try {
          for (final key in uri.queryParametersAll.keys) {
            checkKey(key);
          }
          if (uri.hasFragment) {
            for (final key in Uri.splitQueryString(uri.fragment).keys) {
              checkKey(key);
            }
          }
        } on FormatException {
          warnings.add('无法识别的地址参数');
        } on ArgumentError {
          warnings.add('无法识别的地址参数');
        }
      }
      if (!uri.hasAuthority) return;
      final host = uri.host.replaceFirst(RegExp(r'\.$'), '');
      final ip = InternetAddress.tryParse(host);
      final bytes = ip?.rawAddress;
      if (host == 'localhost' ||
          host.endsWith('.localhost') ||
          host.endsWith('.local') ||
          ip?.isLoopback == true ||
          ip?.isLinkLocal == true ||
          bytes != null &&
              (bytes.length == 4
                  ? bytes[0] == 10 ||
                        bytes[0] == 192 && bytes[1] == 168 ||
                        bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31
                  : bytes[0] & 0xfe == 0xfc)) {
        warnings.add('本机或内网地址');
      }
    }
  }

  inspect(data);
  return warnings;
}

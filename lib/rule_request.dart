part of 'catalog.dart';

typedef ReadRule = Future<String> Function(RuleRequest request);
const ruleResponseLimit = 2 * 1024 * 1024;

/// 一次已展开的请求。调试器只显示请求方式和字段名，不保留请求内容。
class RuleRequest {
  RuleRequest.get(this.uri) : method = 'GET', headers = const {}, body = null;
  RuleRequest._(this.uri, this.method, this.headers, this.body);

  final Uri uri;
  final String method;
  final Map<String, String> headers;
  final String? body;

  String get summary => [
    method,
    if (headers['content-type'] case final type?)
      type.startsWith('application/json') ? 'JSON' : '表单',
    ...headers.keys.where((key) => key != 'content-type'),
  ].join(' · ');

  factory RuleRequest._prepare(
    Json config,
    Map<String, String> vars,
    Uri base, {
    bool postQuery = false,
  }) {
    var uri = _url(config, vars, base);
    if (postQuery) {
      // Kazumi 的 HTML 搜索把整个查询串移到表单中，保留重复字段。
      if (uri.query.isEmpty) throw const FormatException('表单搜索需要查询参数');
      final form = Uri(queryParameters: uri.queryParametersAll).query;
      uri = Uri.parse(uri.toString().split('?').first);
      return RuleRequest._(uri, 'POST', const {
        'content-type': 'application/x-www-form-urlencoded; charset=utf-8',
      }, form);
    }
    final method = (config['method'] as String? ?? 'GET').toUpperCase();
    if (method != 'GET' && method != 'POST') {
      throw const FormatException('规则请求仅支持 GET 或 POST');
    }
    final type = config['bodyType'] ?? 'none';
    final input = config['body'];
    final headers = <String, String>{};
    String? body;
    if (type == 'none') {
      if (input != null) throw const FormatException('请指定请求体格式 bodyType');
    } else if (method != 'POST' || input == null) {
      throw const FormatException('请求体需要 POST 和有效的 body');
    } else if (type == 'json') {
      body = jsonEncode(_renderJson(input, vars));
      headers['content-type'] = 'application/json; charset=utf-8';
    } else if (type == 'form' && input is Json) {
      body = Uri(queryParameters: _fields(input, vars)).query;
      headers['content-type'] =
          'application/x-www-form-urlencoded; charset=utf-8';
    } else {
      throw const FormatException('bodyType 仅支持 json、form 或 none，表单需为对象');
    }
    final custom = config['headers'] as Json? ?? const {};
    final seen = <String>{};
    for (final entry in custom.entries) {
      final key = entry.key.toLowerCase();
      final value = entry.value;
      if (!seen.add(key) ||
          value is! String ||
          value.trim().isEmpty ||
          value.length > 1024 ||
          RegExp(r'[^\x20-\x7e]').hasMatch(value) ||
          value.contains('@')) {
        throw const FormatException('请求头必须是固定、非空且不重复的可打印 ASCII 文本');
      }
      if (key == 'content-type') {
        final mime = value.toLowerCase().replaceAll(' ', '');
        final expected = headers[key]?.split(';').first;
        if (expected == null ||
            (mime != expected && mime != '$expected;charset=utf-8')) {
          throw const FormatException('Content-Type 与请求体格式不一致');
        }
      } else if (const {
        'accept',
        'accept-language',
        'user-agent',
      }.contains(key)) {
        headers[key] = value;
      } else {
        throw const FormatException(
          '请求头仅支持 Accept、Accept-Language、User-Agent 和匹配的 Content-Type',
        );
      }
    }
    return RuleRequest._(uri, method, Map.unmodifiable(headers), body);
  }
}

Future<String> readRule(RuleRequest request) async {
  final uri = https(request.uri.toString());
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  Future<String> send() async {
    final req = await client.openUrl(request.method, uri);
    req.followRedirects = false;
    request.headers.forEach(req.headers.set);
    if (request.body case final body?) {
      final bytes = utf8.encode(body);
      req.contentLength = bytes.length;
      req.add(bytes);
    }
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

Object? _renderJson(Object? value, Map<String, String> vars, [int depth = 0]) {
  if (depth > 32) throw const FormatException('请求体嵌套过深');
  return switch (value) {
    String text => _substitute(text, vars),
    List items => [for (final v in items) _renderJson(v, vars, depth + 1)],
    Json map => map.map(
      (key, v) => MapEntry(key, _renderJson(v, vars, depth + 1)),
    ),
    _ => value,
  };
}

Map<String, dynamic> _fields(Json map, Map<String, String> vars) {
  String scalar(Object? v) {
    if (v is String || v is num || v is bool) return _substitute('$v', vars);
    throw const FormatException('查询与表单字段仅支持文本、数字、布尔值或它们的数组');
  }

  return map.map(
    (key, v) => MapEntry(key, v is List ? v.map(scalar).toList() : scalar(v)),
  );
}

Uri _url(Json request, Map<String, String> vars, Uri base) {
  final address = _substitute(requiredText(request, 'url'), vars, encode: true);
  final uri = https(base.resolve(address).toString());
  final params = request['query'] as Json?;
  if (params == null || params.isEmpty) return uri;
  return uri.replace(
    queryParameters: {...uri.queryParametersAll, ..._fields(params, vars)},
  );
}

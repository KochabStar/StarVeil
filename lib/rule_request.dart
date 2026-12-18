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

/// 只带回固定提示，不传递网页正文、跳转位置或身份信息。
class RuleAccessException extends FormatException {
  const RuleAccessException(super.message);

  static void check(
    int status, {
    String? mitigation,
    String? location,
    String body = '',
  }) {
    if (mitigation?.toLowerCase() == 'challenge' ||
        body.contains('_cf_chl_opt') &&
            body.contains('/cdn-cgi/challenge-platform/')) {
      throw const RuleAccessException('站点要求 Cloudflare 验证');
    }
    if (status == 401 ||
        status >= 300 &&
            status < 400 &&
            location != null &&
            RegExp(
              r'/(login|sign[-_]?in)(/|\.|$)',
              caseSensitive: false,
            ).hasMatch(Uri.tryParse(location)?.path ?? '')) {
      throw const RuleAccessException('站点要求登录或身份认证');
    }
    if (body.isEmpty) return;
    final head = body.substring(0, body.length.clamp(0, 65536)).trimLeft();
    if (head.startsWith('<')) {
      if (RegExp(
            r'<title[^>]*>\s*(登录|登入|请先登录|用户登录|Sign in|Login)(?:\s|<|[-|_])',
            caseSensitive: false,
          ).hasMatch(head) &&
          RegExp(
            r'''type\s*=\s*["']?password''',
            caseSensitive: false,
          ).hasMatch(head)) {
        throw const RuleAccessException('站点要求登录或身份认证');
      }
      if (RegExp(
        r'<title[^>]*>\s*(安全验证|人机验证|访问验证|验证码|请完成验证)',
        caseSensitive: false,
      ).hasMatch(head)) {
        throw const RuleAccessException('站点要求手动验证');
      }
    } else if (head.startsWith('{') && body.length <= 65536) {
      final value = _jsonResponse(body);
      if (value is Json &&
          const {
            '请先登录',
            '请登录',
            '未登录',
            '登录已过期',
            '请重新登录',
          }.contains(value['message'] ?? value['msg'])) {
        throw const RuleAccessException('站点要求登录或身份认证');
      }
    }
  }

  static Object? _jsonResponse(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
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
    RuleAccessException.check(
      res.statusCode,
      mitigation: res.headers['cf-mitigated']?.firstOrNull,
      location: res.headers[HttpHeaders.locationHeader]?.firstOrNull,
    );
    final denied = res.statusCode == 403;
    if (res.statusCode != 200 && !denied) {
      throw HttpException('HTTP ${res.statusCode}');
    }
    final bytes = <int>[];
    await for (final chunk in res) {
      if (denied) {
        bytes.addAll(chunk.take(65536 - bytes.length));
        if (bytes.length >= 65536) break;
        continue;
      }
      if (bytes.length + chunk.length > ruleResponseLimit) {
        throw const FormatException('响应超过 2 MB');
      }
      bytes.addAll(chunk);
    }
    final body = utf8.decode(bytes, allowMalformed: denied);
    RuleAccessException.check(res.statusCode, body: body);
    if (denied) throw const RuleAccessException('站点拒绝访问（HTTP 403）');
    return body;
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

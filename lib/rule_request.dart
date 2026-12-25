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
        'x-requested-with',
      }.contains(key)) {
        headers[key] = value;
      } else {
        throw const FormatException(
          '请求头仅支持 Accept、Accept-Language、User-Agent、X-Requested-With 和匹配的 Content-Type',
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

/// 可取消令牌，用于在新搜索开始或页面销毁时中止在途请求。
class RuleCancelToken {
  bool _cancelled = false;
  final _callbacks = <void Function()>[];
  bool get isCancelled => _cancelled;

  void onCancel(void Function() cb) {
    if (_cancelled) {
      cb();
    } else {
      _callbacks.add(cb);
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final cb in List<void Function()>.of(_callbacks)) {
      try {
        cb();
      } catch (_) {}
    }
    _callbacks.clear();
  }
}

class _AsyncSemaphore {
  _AsyncSemaphore(this.maxConcurrent);
  final int maxConcurrent;
  int _active = 0;
  final _waiters = <Completer<void>>[];

  Future<void> acquire() {
    if (_active < maxConcurrent) {
      _active++;
      return Future<void>.value();
    }
    final c = Completer<void>();
    _waiters.add(c);
    return c.future;
  }

  void release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete();
    } else if (_active > 0) {
      _active--;
    }
  }
}

final _rulePool = _AsyncSemaphore(6);
HttpClient? _sharedRuleClient;

HttpClient _ruleHttpClient() => _sharedRuleClient ??= HttpClient()
  ..connectionTimeout = const Duration(seconds: 6)
  ..idleTimeout = const Duration(seconds: 15);

bool isPrivateNetworkHost(String host) {
  final lower = host.trim().toLowerCase();
  if (lower.isEmpty ||
      lower == 'localhost' ||
      lower.endsWith('.localhost') ||
      lower.endsWith('.local')) {
    return true;
  }
  final ip = InternetAddress.tryParse(lower);
  if (ip == null) return false;
  if (ip.isLoopback || ip.isLinkLocal || ip.isMulticast) return true;
  final raw = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv4 && raw.length == 4) {
    if (raw[0] == 0 || raw[0] == 10 || raw[0] == 127) return true;
    if (raw[0] == 172 && raw[1] >= 16 && raw[1] <= 31) return true;
    if (raw[0] == 192 && raw[1] == 168) return true;
    if (raw[0] == 169 && raw[1] == 254) return true;
    if (raw[0] == 100 && raw[1] >= 64 && raw[1] <= 127) return true;
  } else if (ip.type == InternetAddressType.IPv6 && raw.length == 16) {
    if ((raw[0] & 0xfe) == 0xfc) return true; // fc00::/7 ULA
    if (raw[0] == 0xfe && (raw[1] & 0xc0) == 0x80) return true; // fe80::/10
  }
  return false;
}

Future<String> readRule(
  RuleRequest request, {
  RuleCancelToken? cancel,
}) async {
  if (cancel?.isCancelled == true) {
    throw const HttpException('请求已取消');
  }
  await _rulePool.acquire();
  try {
    if (cancel?.isCancelled == true) {
      throw const HttpException('请求已取消');
    }
    var currentUri = https(request.uri.toString());
    if (isPrivateNetworkHost(currentUri.host)) {
      throw const FormatException('禁止访问本机或内网地址');
    }
    final hasOverrides = HttpOverrides.current != null;
    final client = hasOverrides
        ? (HttpClient()..connectionTimeout = const Duration(seconds: 6))
        : _ruleHttpClient();
    HttpClientRequest? activeReq;
    cancel?.onCancel(() {
      try {
        activeReq?.abort();
      } catch (_) {}
    });

    Future<String> send() async {
      if (cancel?.isCancelled == true) throw const HttpException('请求已取消');
      final req = await client.openUrl(request.method, currentUri);
      activeReq = req;
      req.followRedirects = false;
      request.headers.forEach(req.headers.set);
      if (!request.headers.containsKey('referer')) {
        req.headers.set(HttpHeaders.refererHeader, '${currentUri.origin}/');
      }
      if (request.body case final body?) {
        final bytes = utf8.encode(body);
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close();
      activeReq = null;
      RuleAccessException.check(
        res.statusCode,
        mitigation: res.headers['cf-mitigated']?.firstOrNull,
        location: res.headers[HttpHeaders.locationHeader]?.firstOrNull,
      );
      final denied = res.statusCode == 403;
      if (res.statusCode != 200 && !denied) {
        await res.drain<void>();
        throw HttpException('HTTP ${res.statusCode}');
      }
      final bytes = <int>[];
      await for (final chunk in res) {
        if (cancel?.isCancelled == true) throw const HttpException('请求已取消');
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
      final body = utf8.decode(bytes, allowMalformed: true);
      RuleAccessException.check(res.statusCode, body: body);
      if (denied) throw const RuleAccessException('站点拒绝访问（HTTP 403）');
      return body;
    }

    try {
      return await send().timeout(const Duration(seconds: 12));
    } finally {
      if (hasOverrides) client.close(force: true);
    }
  } finally {
    _rulePool.release();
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

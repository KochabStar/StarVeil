import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

final _format = RegExp(r'\.(srt|ass|ssa|vtt)$', caseSensitive: false);
final _language = RegExp(
  r'^\.([a-z]{2,3}(?:[-_][a-z0-9]{2,8})*)$',
  caseSensitive: false,
);

String? subtitleLanguage(String path) {
  final stem = File(path).uri.pathSegments.last.replaceFirst(_format, '');
  final dot = stem.lastIndexOf('.');
  return dot < 0 ? null : _language.firstMatch(stem.substring(dot))?.group(1);
}

Future<List<String>> findLocalSubtitles(String videoPath) async {
  try {
    final video = File(videoPath);
    if (!await video.exists()) return const [];
    final name = video.uri.pathSegments.last.toLowerCase();
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final matches = <({String path, int priority})>[];
    await for (final file in video.parent.list(followLinks: false)) {
      if (file is! File) continue;
      final fileName = file.uri.pathSegments.last.toLowerCase();
      if (!_format.hasMatch(fileName) || !fileName.startsWith('$stem.')) {
        continue;
      }
      final suffix = fileName.substring(stem.length, fileName.lastIndexOf('.'));
      if (suffix.isNotEmpty && !_language.hasMatch(suffix)) continue;
      final lang = suffix.split(RegExp('[-_]')).first;
      final chinese = const {
        '.zh',
        '.zho',
        '.chs',
        '.cht',
        '.chi',
        '.cn',
      }.contains(lang);
      matches.add((
        path: file.path,
        priority: chinese
            ? 0
            : suffix.isEmpty
            ? 1
            : 2,
      ));
    }
    matches.sort((a, b) {
      final order = a.priority.compareTo(b.priority);
      return order == 0 ? a.path.compareTo(b.path) : order;
    });
    return [for (final match in matches) match.path];
  } on FileSystemException {
    return const [];
  } on FormatException {
    return const [];
  } on ArgumentError {
    return const [];
  }
}

class OnlineSubtitle {
  const OnlineSubtitle(this.fileId, this.name, this.language);
  final int fileId;
  final String name, language;
}

typedef SubtitleRequest = Future<List<int>> Function(
  Uri uri,
  Map<String, String> headers,
  String? body,
);

class OpenSubtitlesClient {
  OpenSubtitlesClient(String apiKey, {SubtitleRequest? request})
    : _key = apiKey.trim(),
      _request = request ?? _http;

  final String _key;
  final SubtitleRequest _request;
  static const maxBytes = 10 * 1024 * 1024;
  static const _timeout = Duration(seconds: 20);
  static const _agent = 'StarVeil v0.0.2';

  static Future<List<int>> _http(
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final request = await client
          .openUrl(body == null ? 'GET' : 'POST', uri)
          .timeout(_timeout);
      // API 密钥只允许发给固定的 API 地址。
      request.followRedirects = !headers.containsKey('Api-Key');
      headers.forEach(request.headers.set);
      if (body != null) request.write(body);
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != 200) {
        throw HttpException('字幕请求失败 (${response.statusCode})');
      }
      if (response.contentLength > maxBytes) {
        throw const FormatException('字幕超过 10 MB');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(_timeout)) {
        if (bytes.length + chunk.length > maxBytes) {
          throw const FormatException('字幕超过 10 MB');
        }
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _api(
    String path, {
    Map<String, String>? query,
    Map<String, Object>? body,
  }) async {
    if (_key.isEmpty || _key.contains(RegExp(r'[\r\n]'))) {
      throw const FormatException('请填写有效的 API Key');
    }
    final uri = Uri.https('api.opensubtitles.com', '/api/v1/$path', query);
    final bytes = await _request(uri, {
      'Api-Key': _key,
      'User-Agent': _agent,
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
    }, body == null ? null : jsonEncode(body));
    if (bytes.length > maxBytes) throw const FormatException('响应过大');
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic>) throw const FormatException('响应格式无效');
    return data;
  }

  Future<List<OnlineSubtitle>> search(String query) async {
    if (query.trim().isEmpty) return const [];
    final json = await _api('subtitles', query: {'query': query.trim()});
    final results = <OnlineSubtitle>[];
    if (json['data'] case final List rows) {
      for (final row in rows) {
        if (row case {
          'attributes': {'language': String language, 'files': List files},
        }) {
          for (final file in files) {
            if (file case {'file_id': int id, 'file_name': String name}
                when id > 0) {
              results.add(OnlineSubtitle(id, name, language));
            }
          }
        }
      }
    }
    return results;
  }

  void _checkName(String name) {
    if (name.trim().isEmpty ||
        name.contains('..') ||
        name.contains(RegExp(r'[\\/:\x00-\x1f]|%[\da-fA-F]{2}'))) {
      throw const FormatException('字幕文件名无效');
    }
  }

  Future<String> download(
    OnlineSubtitle subtitle, {
    Directory? directory,
  }) async {
    _checkName(subtitle.name);
    if (subtitle.fileId <= 0) throw const FormatException('字幕编号无效');
    final data = await _api(
      'download',
      body: {'file_id': subtitle.fileId, 'sub_format': 'srt'},
    );
    final link = data['link'];
    final uri = link is String ? Uri.tryParse(link) : null;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('字幕地址无效');
    }
    final name = data['file_name'] ?? subtitle.name;
    if (name is! String) throw const FormatException('字幕文件名无效');
    _checkName(name);
    final ext = _format.firstMatch(name)?.group(1)?.toLowerCase();
    if (ext == null) throw const FormatException('不支持的字幕格式');
    final bytes = await _request(uri, const {'User-Agent': _agent}, null);
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('字幕为空或超过 10 MB');
    }
    // 仅使用白名单扩展名，远端名称永不参与路径拼接。
    final temp = await (directory ?? Directory.systemTemp).createTemp(
      'starveil_sub_',
    );
    final file = File('${temp.path}/subtitle.$ext');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }
}

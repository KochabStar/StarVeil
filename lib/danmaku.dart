import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import 'catalog.dart';

enum CommentMode { scroll, top, bottom }

class TimedComment {
  const TimedComment(this.ms, this.text, this.mode, this.rgb);
  final int ms, rgb;
  final String text;
  final CommentMode mode;

  static TimedComment? parse(Object? row) {
    int? ms, color;
    Object? mode, text;
    if (row is List && row.length >= 2 && row[0] is int) {
      ms = row[0];
      text = row[1];
      if (row.length > 2) mode = row[2];
      if (row.length > 3) color = int.tryParse('${row[3]}');
    } else if (row is Json && row['p'] is String) {
      final p = (row['p'] as String).split(',');
      if (p.length < 3) return null;
      final seconds = double.tryParse(p[0]);
      if (seconds == null ||
          !seconds.isFinite ||
          seconds < 0 ||
          seconds > 864000) {
        return null;
      }
      ms = (seconds * 1000).round();
      mode = p[1];
      color = int.tryParse(p[2]);
      text = row['m'];
    }
    if (ms == null || ms < 0 || text is! String) return null;
    final body = text.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    if (body.isEmpty || body.length > 300) return null;
    final kind = switch ('$mode') {
      'top' || '5' => CommentMode.top,
      'bottom' || '4' => CommentMode.bottom,
      'scroll' || 'null' || '1' || '2' || '3' => CommentMode.scroll,
      _ => null,
    };
    if (kind == null) return null;
    return TimedComment(
      ms,
      body,
      kind,
      color != null && color >= 0 && color <= 0xffffff ? color : 0xffffff,
    );
  }
}

List<TimedComment> parseComments(Object? rows) {
  if (rows is! List) throw const FormatException('缺少弹幕列表');
  if (rows.length > 50000) throw const FormatException('单集弹幕超过 50000 条');
  final valid = rows.map(TimedComment.parse).whereType<TimedComment>().toList();
  if (rows.isNotEmpty && valid.isEmpty) throw const FormatException('未找到有效弹幕');
  valid.sort((a, b) => a.ms.compareTo(b.ms));
  return valid;
}

List<TimedComment> parseCommentFile(String raw) {
  final content = raw.trimLeft();
  if (content.startsWith('<')) {
    if (content.contains('<!DOCTYPE')) throw const FormatException('不支持 DTD');
    final doc = XmlDocument.parse(content);
    return parseComments([
      for (final d in doc.findAllElements('d'))
        if ((d.getAttribute('p') ?? '').split(',') case [
          final time,
          final mode,
          _,
          final color,
          ...,
        ])
          {'p': '$time,$mode,$color', 'm': d.innerText},
    ]);
  }
  final json = jsonDecode(content);
  return parseComments(json is Json ? json['comments'] : json);
}

class CommentStyle {
  CommentStyle({
    this.enabled = true,
    this.opacity = .9,
    this.speed = 1,
    this.rows = 6,
    this.blocked = '',
    this.modes = const {...CommentMode.values},
  });
  bool enabled;
  double opacity, speed;
  int rows;
  String blocked;
  Set<CommentMode> modes;
  Json get data => {
    'enabled': enabled,
    'opacity': opacity,
    'speed': speed,
    'rows': rows,
    'blocked': blocked,
    'modes': modes.map((e) => e.name).toList(),
  };
  factory CommentStyle.fromJson(Json v) => CommentStyle(
    enabled: v['enabled'] ?? true,
    opacity: ((v['opacity'] as num?) ?? .9).clamp(.2, 1).toDouble(),
    speed: ((v['speed'] as num?) ?? 1).clamp(.5, 2).toDouble(),
    rows: ((v['rows'] as int?) ?? 6).clamp(1, 12),
    blocked: v['blocked'] ?? '',
    modes: CommentMode.values
        .where(
          (m) => v['modes'] == null || (v['modes'] as List).contains(m.name),
        )
        .toSet(),
  );
  List<TimedComment> filter(Iterable<TimedComment> comments) {
    final words = blocked
        .toLowerCase()
        .split(RegExp('[,，\n]'))
        .map((w) => w.trim())
        .where((w) => w.isNotEmpty)
        .toSet();
    return comments
        .where(
          (c) =>
              modes.contains(c.mode) &&
              !words.any(c.text.toLowerCase().contains),
        )
        .toList();
  }
}

class EpisodeMatch {
  const EpisodeMatch(this.id, this.series, this.episode);
  final int id;
  final String series, episode;
  String get label => '$series · $episode';
}

typedef CommentRequest = Future<Json> Function(
  Uri uri,
  Map<String, String> headers,
);

/// 只响应用户主动发起的检索与读取。应用凭据仅保留在当前进程内。
class DandanClient {
  DandanClient(String appId, String secret, {CommentRequest? request})
    : _id = appId.trim(),
      _secret = secret.trim(),
      _send = request ?? _fetch;
  final String _id, _secret;
  final CommentRequest _send;
  final _results = <int, ({DateTime date, List<TimedComment> data})>{};
  final _searches = <String, ({DateTime date, List<EpisodeMatch> data})>{};
  static const ttl = Duration(hours: 2);
  static Future<Json> _fetch(Uri url, Map<String, String> headers) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    Future<Json> send() async {
      final req = await client.getUrl(url);
      req.followRedirects = false;
      headers.forEach((key, value) => req.headers.set(key, value));
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final bytes = <int>[];
      await for (final chunk in res) {
        if (bytes.length + chunk.length > 10 * 1024 * 1024) {
          throw const FormatException('弹幕响应过大');
        }
        bytes.addAll(chunk);
      }
      final result = jsonDecode(utf8.decode(bytes));
      if (result is! Json) throw const FormatException('响应格式无效');
      return result;
    }

    try {
      return await send().timeout(const Duration(seconds: 16));
    } finally {
      client.close(force: true);
    }
  }

  Future<Json> _get(String path, Map<String, String> params) async {
    if (_id.isEmpty || _secret.isEmpty) throw StateError('未配置弹弹play');
    final uri = Uri.https('api.dandanplay.net', path, params);
    final time = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final signature = base64Encode(
      sha256.convert(utf8.encode('$_id$time${uri.path}$_secret')).bytes,
    );
    final result = await _send(uri, {
      'X-AppId': _id,
      'X-Timestamp': '$time',
      'X-Signature': signature,
      'Accept': 'application/json',
    });
    if (result['success'] == false) throw const HttpException('服务拒绝了请求');
    return result;
  }

  Future<List<EpisodeMatch>> search(String name, {bool cache = true}) async {
    final query = name.trim();
    if (query.isEmpty) return [];
    final previous = _searches[query];
    if (cache &&
        previous != null &&
        DateTime.now().difference(previous.date) < ttl) {
      return previous.data;
    }
    final json = await _get('/api/v2/search/episodes', {
      'anime': query,
      'v2': 'true',
    });
    final matches = <int, EpisodeMatch>{};
    if (json['animes'] is! List) throw const FormatException('无效搜索结果');
    for (final anime in (json['animes'] as List).whereType<Json>()) {
      final episodes = anime['episodes'];
      if (episodes is! List) continue;
      for (final ep in episodes.whereType<Json>()) {
        final id = int.tryParse('${ep['episodeId']}');
        if (id == null || id <= 0) continue;
        matches[id] = EpisodeMatch(
          id,
          '${anime['animeTitle'] ?? query}',
          '${ep['episodeTitle'] ?? id}',
        );
      }
    }
    final data = matches.values.toList();
    if (cache) {
      if (_searches.length >= 8) _searches.remove(_searches.keys.first);
      _searches[query] = (date: DateTime.now(), data: data);
    }
    return data;
  }

  Future<List<TimedComment>> comments(int id, {bool cache = true}) async {
    if (id <= 0) throw const FormatException('无效的剧集编号');
    final previous = _results[id];
    if (cache &&
        previous != null &&
        DateTime.now().difference(previous.date) < ttl) {
      return previous.data;
    }
    final json = await _get('/api/v2/comment/$id', {'withRelated': 'true'});
    final data = parseComments(json['comments']);
    if (cache) {
      if (_results.length >= 4) _results.remove(_results.keys.first);
      _results[id] = (date: DateTime.now(), data: data);
    }
    return data;
  }
}

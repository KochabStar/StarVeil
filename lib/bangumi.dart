import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart' show Database;

import 'catalog.dart';

part 'bangumi_account.dart';

class SubjectTag {
  const SubjectTag(this.name, this.count);
  final String name;
  final int count;
}

class SubjectComment {
  const SubjectComment({
    required this.userName,
    required this.avatar,
    required this.comment,
    required this.rate,
    this.updatedAt,
  });

  final String userName;
  final String avatar;
  final String comment;
  final int rate;
  final DateTime? updatedAt;
}

class SubjectCharacter {
  const SubjectCharacter({
    required this.id,
    required this.name,
    required this.relation,
    required this.image,
    this.actors = const [],
  });

  final int id;
  final String name;
  final String relation;
  final String image;
  final List<String> actors;
}

class SubjectPerson {
  const SubjectPerson({
    required this.id,
    required this.name,
    required this.relation,
    required this.image,
  });

  final int id;
  final String name;
  final String relation;
  final String image;
}

class SubjectRelation {
  const SubjectRelation({
    required this.id,
    required this.type,
    required this.title,
    required this.original,
    required this.relation,
    required this.image,
  });

  final int id;
  final int type;
  final String title;
  final String original;
  final String relation;
  final String image;

  bool get isAnime => type == 2;
}

String _safeBgmImage(Object? rawImages) {
  if (rawImages is! Json) return '';
  for (final key in ['common', 'medium', 'large', 'small', 'grid']) {
    final raw = rawImages[key];
    if (raw is! String) continue;
    final uri = Uri.tryParse(raw.trim());
    if (uri != null &&
        ['http', 'https'].contains(uri.scheme) &&
        (uri.host == 'bgm.tv' || uri.host.endsWith('.bgm.tv')) &&
        uri.userInfo.isEmpty) {
      return uri.replace(scheme: 'https').toString();
    }
  }
  return '';
}

/// 日历使用旧版字段，榜单、搜索、详情使用 v0 字段。
class Subject {
  final int id;
  final String title, original, cover, summary, date;
  final List<String> aliases;
  final int rank, episodes, ratingTotal;
  final double score;
  final List<int> ratingCounts;
  final List<SubjectTag> tags;

  const Subject._(
    this.id,
    this.title,
    this.original,
    this.aliases,
    this.cover,
    this.summary,
    this.date,
    this.rank,
    this.episodes,
    this.ratingTotal,
    this.score,
    this.ratingCounts,
    this.tags,
  );

  static Subject? parse(Object? value) {
    if (value is! Json || value['nsfw'] == true || value['nsfw'] == 1) {
      return null;
    }
    String text(Object? v) => v is String ? v.trim() : '';
    int number(Object? v) => int.tryParse('$v') ?? 0;
    if (value['type'] != null && number(value['type']) != 2) return null;
    final id = number(value['id']);
    final original = text(value['name']);
    final cn = text(value['name_cn']);
    if (id <= 0 || (cn.isEmpty && original.isEmpty)) return null;
    final rating = value['rating'] is Json
        ? value['rating'] as Json
        : <String, dynamic>{};
    final images = value['images'] is Json
        ? value['images'] as Json
        : <String, dynamic>{};
    final score = double.tryParse('${rating['score']}') ?? 0;
    final ratingTotal = number(rating['total']);
    final countMap = rating['count'];
    final counts = countMap is Map
        ? [for (var i = 1; i <= 10; i++) number(countMap['$i']).clamp(0, 1 << 30)]
        : const <int>[];
    final hasCounts = counts.any((n) => n > 0);
    final tags = <SubjectTag>[];
    final rawTags = value['tags'];
    if (rawTags is List) {
      final seen = <String>{};
      for (final item in rawTags.whereType<Json>()) {
        final name = text(item['name']);
        if (name.isEmpty || !seen.add(name)) continue;
        final count = number(item['count']);
        tags.add(SubjectTag(name, count > 0 ? count : 0));
        if (tags.length >= 20) break;
      }
    }
    final cover = _safeBgmImage(images);
    final aliases = <String>{};
    final box = value['infobox'];
    if (box is List) {
      for (final row in box.whereType<Json>()) {
        if (row['key'] != '别名') continue;
        final raw = row['value'] ?? row['values'];
        for (final item in raw is List ? raw : [raw]) {
          final name = text(item is Json ? item['v'] : item);
          if (name.isNotEmpty && name != original && name != cn) {
            aliases.add(name);
          }
        }
      }
    }
    return Subject._(
      id,
      cn.isEmpty ? original : cn,
      original,
      aliases.take(24).toList(),
      cover,
      text(value['summary']),
      text(value['date'] ?? value['air_date']),
      number(rating['rank'] ?? value['rank']),
      number(value['total_episodes']) > 0
          ? number(value['total_episodes'])
          : number(value['eps'] ?? value['eps_count']),
      ratingTotal > 0 ? ratingTotal : 0,
      score > 0 && score <= 10 ? score : 0,
      hasCounts ? counts : const [],
      tags,
    );
  }

  String get work => 'bgm:$id';
  String get rating => score > 0 ? score.toStringAsFixed(1) : '暂无评分';
  Json get json => {
    'id': id,
    'name': original,
    'name_cn': title,
    if (aliases.isNotEmpty)
      'infobox': [
        {'key': '别名', 'value': aliases},
      ],
    'images': {'common': cover},
    'summary': summary,
    'date': date,
    'rating': {
      'rank': rank,
      'score': score,
      if (ratingTotal > 0) 'total': ratingTotal,
      if (ratingCounts.length == 10)
        'count': {for (var i = 0; i < 10; i++) '${i + 1}': ratingCounts[i]},
    },
    if (tags.isNotEmpty)
      'tags': [
        for (final t in tags) {'name': t.name, 'count': t.count},
      ],
    'eps': episodes,
  };

  // 此引用只用于作品详情、追更与收藏，绝不作为可播放线路。
  Binding get reference => Binding({
    'key': 'subject:$id',
    'work': work,
    'source': '@bangumi',
    'sourceName': 'Bangumi',
    'title': title,
    'kind': 'subject',
    'season': 0,
    'number': 0,
    'cut': '',
    'year': DateTime.tryParse(date)?.year,
    'subject': json,
  });
}

typedef PublicRequest = Future<Object?> Function(Uri uri, Json? body);

class BrowseResult<T> {
  const BrowseResult(this.data, {this.offline = false});
  final T data;
  final bool offline;
}

class Bangumi {
  Bangumi(this.db, {PublicRequest? request}) : _request = request ?? _fetch {
    db.execute(
      'CREATE TABLE IF NOT EXISTS bangumi_cache (key TEXT PRIMARY KEY, saved INTEGER NOT NULL, value TEXT NOT NULL)',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bangumi_cache_saved ON bangumi_cache(saved DESC)',
    );
  }
  final Database db;
  final PublicRequest _request;
  bool _closed = false;
  void close() => _closed = true;
  static const pageSize = 20;
  static const userAgent = String.fromEnvironment(
    'BANGUMI_USER_AGENT',
    defaultValue: 'app.starveil/StarVeil/0.0.1',
  );
  static HttpClient? _sharedClient;

  static HttpClient _httpClient() => _sharedClient ??= HttpClient()
    ..userAgent = userAgent
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 15);

  static Future<Object?> _fetch(Uri uri, Json? body) =>
      _requestApi(body == null ? 'GET' : 'POST', uri, body, null);

  static Future<Object?> _requestApi(
    String method,
    Uri uri,
    Json? body,
    String? token,
  ) async {
    if ((uri.origin != 'https://api.bgm.tv' &&
            uri.origin != 'https://next.bgm.tv') ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Bangumi 地址无效');
    }
    final client = _httpClient();
    Future<Object?> send() async {
      final request = await client.openUrl(method, uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response = await request.close();
      if (token != null) {
        if (method != 'GET' &&
            const {200, 201, 202, 204}.contains(response.statusCode)) {
          await response.drain<void>();
          return null;
        }
        if (method != 'GET' || response.statusCode != 200) {
          await response.drain<void>();
          throw BangumiRequestError(response.statusCode);
        }
      }
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw HttpException('Bangumi HTTP ${response.statusCode}');
      }
      final bytes = <int>[];
      await for (final part in response) {
        if (bytes.length + part.length > 6 * 1024 * 1024) {
          throw const FormatException('资料过大');
        }
        bytes.addAll(part);
      }
      return jsonDecode(utf8.decode(bytes));
    }

    return send().timeout(const Duration(seconds: 14));
  }

  ({T data, int saved})? _cached<T>(String key, T Function(Object?) parse) {
    final row = db.select('SELECT saved,value FROM bangumi_cache WHERE key=?', [
      key,
    ]).firstOrNull;
    if (row == null) return null;
    try {
      return (
        data: parse(jsonDecode(row['value'])),
        saved: row['saved'] as int,
      );
    } on FormatException {
      return null;
    }
  }

  // 只缓存公开目录和条目。搜索请求与搜索结果不写入数据库。
  Future<BrowseResult<T>> _read<T>(
    Uri uri,
    T Function(Object?) parse, {
    required bool persist,
    required bool refresh,
    Duration ttl = const Duration(hours: 6),
  }) async {
    if (_closed) throw StateError('片库已关闭');
    final key = uri.toString();
    final now = DateTime.now().millisecondsSinceEpoch;
    final cached = _cached(key, parse);
    if (cached != null && !refresh && now - cached.saved < ttl.inMilliseconds) {
      return BrowseResult(cached.data);
    }
    try {
      final value = await _request(uri, null);
      final data = parse(value);
      if (persist && !_closed) {
        db.execute('INSERT OR REPLACE INTO bangumi_cache VALUES(?,?,?)', [
          key,
          now,
          jsonEncode(value),
        ]);
        db.execute(
          'DELETE FROM bangumi_cache WHERE key IN (SELECT key FROM bangumi_cache ORDER BY saved DESC, rowid DESC LIMIT -1 OFFSET 160)',
        );
      }
      return BrowseResult(data);
    } on Exception {
      if (cached != null) return BrowseResult(cached.data, offline: true);
      rethrow;
    }
  }

  static List<Subject> _items(Object? raw) {
    if (raw is! List) throw const FormatException('缺少条目列表');
    final unique = <int, Subject>{};
    for (final row in raw) {
      final s = Subject.parse(row);
      if (s != null) unique[s.id] = s;
    }
    return unique.values.toList();
  }

  static List<Subject> _page(Object? raw) {
    if (raw is! Json) throw const FormatException('缺少条目数据');
    return _items(raw['data']);
  }

  static final _calendarUri = Uri.https('api.bgm.tv', '/calendar');
  static const _calendarTtl = Duration(hours: 2);

  static Map<int, List<Subject>> _parseCalendar(Object? data) {
    if (data is! List) throw const FormatException('日历格式无效');
    final days = <int, List<Subject>>{};
    for (final group in data.whereType<Json>()) {
      final weekday = group['weekday'];
      final day = weekday is Json ? weekday['id'] : null;
      if (day is int && day >= 1 && day <= 7) {
        days[day] = _items(group['items']);
      }
    }
    if (days.isEmpty) throw const FormatException('缺少星期信息');
    return days;
  }

  // 追更页只读有效的本地放送表，不因打开片库而发起网络请求。
  ({Set<String> works, DateTime until})? scheduleAt(DateTime now) {
    final schedule = _cached(_calendarUri.toString(), _parseCalendar);
    if (schedule == null) return null;
    final saved = DateTime.fromMillisecondsSinceEpoch(schedule.saved);
    final expires = saved.add(_calendarTtl);
    if (now.isBefore(saved) || !now.isBefore(expires)) return null;
    final midnight = DateTime(now.year, now.month, now.day + 1);
    final works = <String>{};
    for (final subject in schedule.data[now.weekday] ?? <Subject>[]) {
      final premiere = DateTime.tryParse(subject.date);
      if (premiere == null || premiere.isBefore(midnight)) {
        works.add(subject.work);
      }
    }
    return (
      works: works,
      until: expires.isBefore(midnight) ? expires : midnight,
    );
  }

  Future<BrowseResult<Map<int, List<Subject>>>> calendar({
    bool persist = true,
    bool refresh = false,
  }) => _read(
    _calendarUri,
    _parseCalendar,
    persist: persist,
    refresh: refresh,
    ttl: _calendarTtl,
  );

  Future<BrowseResult<List<Subject>>> ranking({
    bool persist = true,
    bool refresh = false,
    int offset = 0,
  }) => _read(
    Uri.https('api.bgm.tv', '/v0/subjects', {
      'type': '2',
      'sort': 'rank',
      'limit': '$pageSize',
      if (offset > 0) 'offset': '$offset',
    }),
    _page,
    persist: persist,
    refresh: refresh,
  );

  Future<BrowseResult<List<Subject>>> browse({
    String tag = '',
    String sort = 'rank',
    int offset = 0,
    bool persist = true,
    bool refresh = false,
  }) async {
    final cleanTag = tag.trim();
    if (cleanTag.isEmpty && sort == 'rank') {
      return ranking(persist: persist, refresh: refresh, offset: offset);
    }
    final validSort = const {'rank', 'heat', 'score'}.contains(sort)
        ? sort
        : 'rank';
    final uri = Uri.https('api.bgm.tv', '/v0/search/subjects', {
      'limit': '$pageSize',
      if (offset > 0) 'offset': '$offset',
    });
    final filter = <String, dynamic>{
      'type': [2],
      if (cleanTag.isNotEmpty) 'tag': [cleanTag],
      if (validSort == 'rank') 'rank': ['>0', '<=99999'],
    };
    final items = _page(
      await _request(uri, {
        'keyword': '',
        'sort': validSort,
        'filter': filter,
      }),
    );
    return BrowseResult(items);
  }

  Future<List<Subject>> search(
    String query, {
    int offset = 0,
    String sort = 'match',
    String tag = '',
  }) async {
    if (query.trim().isEmpty) return [];
    final cleanTag = tag.trim();
    final validSort = const {'match', 'heat', 'rank', 'score'}.contains(sort)
        ? sort
        : 'match';
    return _page(
      await _request(
        Uri.https('api.bgm.tv', '/v0/search/subjects', {
          'limit': '$pageSize',
          if (offset > 0) 'offset': '$offset',
        }),
        {
          'keyword': query.trim(),
          'sort': validSort,
          'filter': {
            'type': [2],
            if (cleanTag.isNotEmpty) 'tag': [cleanTag],
          },
        },
      ),
    );
  }

  static List<SubjectCharacter> _parseCharacters(Object? raw) {
    if (raw is! List) throw const FormatException('角色数据无效');
    final list = <SubjectCharacter>[];
    for (final row in raw.whereType<Json>()) {
      final id = int.tryParse('${row['id']}') ?? 0;
      final name = '${row['name'] ?? ''}'.trim();
      if (id <= 0 || name.isEmpty) continue;
      final relation = '${row['relation'] ?? ''}'.trim();
      final actors = <String>[];
      final rawActors = row['actors'];
      if (rawActors is List) {
        for (final a in rawActors.whereType<Json>()) {
          final actorName = '${a['name'] ?? ''}'.trim();
          if (actorName.isNotEmpty && !actors.contains(actorName)) {
            actors.add(actorName);
          }
        }
      }
      list.add(
        SubjectCharacter(
          id: id,
          name: name,
          relation: relation,
          image: _safeBgmImage(row['images']),
          actors: actors,
        ),
      );
    }
    return list;
  }

  static List<SubjectPerson> _parsePersons(Object? raw) {
    if (raw is! List) throw const FormatException('制作人员数据无效');
    final list = <SubjectPerson>[];
    for (final row in raw.whereType<Json>()) {
      final id = int.tryParse('${row['id']}') ?? 0;
      final name = '${row['name'] ?? ''}'.trim();
      if (id <= 0 || name.isEmpty) continue;
      list.add(
        SubjectPerson(
          id: id,
          name: name,
          relation: '${row['relation'] ?? ''}'.trim(),
          image: _safeBgmImage(row['images']),
        ),
      );
    }
    return list;
  }

  static List<SubjectRelation> _parseRelations(Object? raw) {
    if (raw is! List) throw const FormatException('关联条目数据无效');
    final list = <SubjectRelation>[];
    final seen = <int>{};
    for (final row in raw.whereType<Json>()) {
      final id = int.tryParse('${row['id']}') ?? 0;
      final original = '${row['name'] ?? ''}'.trim();
      final cn = '${row['name_cn'] ?? ''}'.trim();
      if (id <= 0 || (cn.isEmpty && original.isEmpty) || !seen.add(id)) {
        continue;
      }
      list.add(
        SubjectRelation(
          id: id,
          type: int.tryParse('${row['type']}') ?? 0,
          title: cn.isEmpty ? original : cn,
          original: original,
          relation: '${row['relation'] ?? ''}'.trim(),
          image: _safeBgmImage(row['images']),
        ),
      );
    }
    return list;
  }

  static List<SubjectComment> _parseComments(Object? raw) {
    final rows = raw is Json ? raw['data'] : raw;
    if (rows is! List) throw const FormatException('吐槽数据无效');
    final list = <SubjectComment>[];
    for (final row in rows.whereType<Json>()) {
      final text = '${row['comment'] ?? ''}'.trim();
      if (text.isEmpty) continue;
      final user = row['user'] is Json
          ? row['user'] as Json
          : const <String, dynamic>{};
      final nickname = '${user['nickname'] ?? ''}'.trim();
      final username = '${user['username'] ?? ''}'.trim();
      final rate = (int.tryParse('${row['rate']}') ?? 0).clamp(0, 10);
      final ts = int.tryParse('${row['updatedAt'] ?? row['updated_at']}');
      list.add(
        SubjectComment(
          userName: nickname.isNotEmpty
              ? nickname
              : (username.isNotEmpty ? username : 'Bangumi 用户'),
          avatar: _safeBgmImage(user['avatar']),
          comment: text,
          rate: rate,
          updatedAt: ts != null && ts > 0
              ? DateTime.fromMillisecondsSinceEpoch(ts * 1000)
              : null,
        ),
      );
    }
    return list;
  }

  Future<BrowseResult<List<SubjectCharacter>>> characters(
    int id, {
    bool persist = true,
    bool refresh = false,
  }) => _read(
    Uri.https('api.bgm.tv', '/v0/subjects/$id/characters'),
    _parseCharacters,
    persist: persist,
    refresh: refresh,
  );

  Future<BrowseResult<List<SubjectPerson>>> persons(
    int id, {
    bool persist = true,
    bool refresh = false,
  }) => _read(
    Uri.https('api.bgm.tv', '/v0/subjects/$id/persons'),
    _parsePersons,
    persist: persist,
    refresh: refresh,
  );

  Future<BrowseResult<List<SubjectRelation>>> relations(
    int id, {
    bool persist = true,
    bool refresh = false,
  }) => _read(
    Uri.https('api.bgm.tv', '/v0/subjects/$id/subjects'),
    _parseRelations,
    persist: persist,
    refresh: refresh,
  );

  Future<List<SubjectComment>> comments(int id, {int offset = 0}) async =>
      _parseComments(
        await _request(
          Uri.https('next.bgm.tv', '/p1/subjects/$id/comments', {
            'limit': '$pageSize',
            if (offset > 0) 'offset': '$offset',
          }),
          null,
        ),
      );

  Future<BrowseResult<Subject>> subject(
    int id, {
    bool persist = true,
    bool refresh = false,
  }) => _read(
    Uri.https('api.bgm.tv', '/v0/subjects/$id'),
    (data) {
      final subject = Subject.parse(data);
      if (subject == null || subject.id != id) {
        throw const FormatException('条目不匹配');
      }
      return subject;
    },
    persist: persist,
    refresh: refresh,
  );
}

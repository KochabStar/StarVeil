part of 'bangumi.dart';

typedef AccountRequest = Future<Object?> Function(
  String method,
  Uri uri,
  Json? body,
  String token,
);

class BangumiRequestError implements Exception {
  const BangumiRequestError(this.status);
  final int status;
  String get message => switch (status) {
    401 => '访问令牌无效或已过期，请重新连接',
    403 => '账号没有此操作的权限，请检查授权范围',
    404 => '找不到该条目或无权查看',
    429 => '请求过于频繁，请稍后重试',
    _ => 'Bangumi 请求失败（HTTP $status）',
  };
}

class CollectionEntry {
  const CollectionEntry(this.ref, this.type, this.private);
  final Binding ref;
  final int type;
  final bool private;
  String get label => const ['未收藏', '想看', '看过', '在看', '搁置', '抛弃'][type];

  static CollectionEntry? parse(Object? row, {Binding? expected}) {
    if (row is! Json || row['subject_type'] != 2 || row['private'] is! bool) {
      return null;
    }
    final id = row['subject_id'], type = row['type'];
    if (id is! int || id <= 0 || type is! int || type < 1 || type > 5) {
      return null;
    }
    final subject = Subject.parse(row['subject']);
    if (row['subject'] != null && subject == null) return null;
    final ref = subject?.reference ?? expected;
    if (ref == null ||
        ref.work != 'bgm:$id' ||
        expected != null && expected.work != ref.work) {
      return null;
    }
    return CollectionEntry(ref, type, row['private']);
  }
}

typedef CollectionPage = ({List<CollectionEntry> entries, int? next});

/// 账号响应与公开目录缓存隔离。断开后，旧请求的结果不再可用。
class BangumiAccount {
  BangumiAccount._(this._token, this._request);
  String? _token;
  final AccountRequest _request;
  late final String username, nickname;
  late final int id;

  static Future<BangumiAccount> connect(
    String input, {
    AccountRequest? request,
  }) async {
    final token = input.trim();
    if (token.isEmpty ||
        token.length > 4096 ||
        RegExp(r'[^\x21-\x7e]').hasMatch(token)) {
      throw const FormatException('访问令牌格式无效');
    }
    final account = BangumiAccount._(token, request ?? Bangumi._requestApi);
    final data = await account._send('/v0/me');
    if (data is! Json || data['id'] is! int || data['id'] <= 0) {
      throw const FormatException('账号信息无效');
    }
    account.id = data['id'];
    account.username = requiredText(data, 'username');
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(account.username)) {
      throw const FormatException('用户名无效');
    }
    final name = data['nickname'];
    account.nickname = name is String && name.isNotEmpty
        ? name
        : account.username;
    return account;
  }

  void close() => _token = null;

  Future<Object?> _send(
    String path, {
    Map<String, String>? query,
    String method = 'GET',
    Json? body,
  }) async {
    final token = _token;
    if (token == null) throw const BangumiRequestError(401);
    final value = await _request(
      method,
      Uri.https('api.bgm.tv', path, query),
      body,
      token,
    );
    if (_token == null) throw const BangumiRequestError(401);
    return value;
  }

  Future<({List data, int? next})> _page(
    String path,
    int offset,
    int limit,
    Map<String, String> filter,
  ) async {
    final response = await _send(
      path,
      query: {...filter, 'limit': '$limit', 'offset': '$offset'},
    );
    if (response is! Json ||
        response['data'] is! List ||
        response['total'] is! int ||
        response['offset'] != offset) {
      throw const FormatException('分页数据不完整');
    }
    final rows = response['data'] as List;
    final total = response['total'] as int;
    final end = offset + rows.length;
    if (end > total || rows.length > limit || rows.isEmpty && end < total) {
      throw const FormatException('分页数据不一致');
    }
    return (data: rows, next: end < total ? end : null);
  }

  Future<CollectionPage> collections({int offset = 0}) async {
    final page = await _page('/v0/users/$username/collections', offset, 20, {
      'subject_type': '2',
    });
    return (
      entries: page.data
          .map(CollectionEntry.parse)
          .whereType<CollectionEntry>()
          .toList(),
      next: page.next,
    );
  }

  Future<CollectionEntry?> collection(int subject, Binding expected) async {
    try {
      final data = await _send('/v0/users/$username/collections/$subject');
      final entry = CollectionEntry.parse(data, expected: expected);
      if (entry == null) throw const FormatException('收藏条目不匹配');
      return entry;
    } on BangumiRequestError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<List<Json>> episodes(int subject) async {
    final rows = <Json>[];
    int? offset = 0;
    while (offset != null) {
      final page = await _page(
        '/v0/users/-/collections/$subject/episodes',
        offset,
        200,
        {'episode_type': '0'},
      );
      if (page.data.any((v) => v is! Json) ||
          rows.length + page.data.length > 10000) {
        throw const FormatException('章节数据无效或过多');
      }
      rows.addAll(page.data.cast<Json>());
      offset = page.next;
    }
    return rows;
  }

  Future<void> addCollection(int subject, {required bool watching}) async {
    await _send(
      '/v0/users/-/collections/$subject',
      method: 'POST',
      body: {'type': watching ? 3 : 1, 'private': true},
    );
  }

  Future<void> startWatching(int subject) async {
    await _send(
      '/v0/users/-/collections/$subject',
      method: 'PATCH',
      body: {'type': 3},
    );
  }

  Future<void> markWatched(int subject, List<int> ids) async {
    if (ids.isEmpty) return;
    await _send(
      '/v0/users/-/collections/$subject/episodes',
      method: 'PATCH',
      body: {'episode_id': ids, 'type': 2},
    );
  }
}

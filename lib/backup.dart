import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'catalog.dart';
import 'danmaku.dart';
import 'playback_options.dart';

const backupLimit = 8 * 1024 * 1024;
const backupCategories = {
  'favorite': '收藏',
  'follow': '追更',
  'watch': '观看进度',
  'preference': '线路偏好',
  'playbackOptions': '播放设置',
  'danmakuStyle': '弹幕设置',
  'danmakuMatch': '弹幕匹配',
  'link': '分集关联',
  'seriesLink': '作品关联',
  'subscription': '公开订阅',
  'repository': '公开仓库',
};

typedef RecordKey = ({String category, String id});
typedef BackupRows = Map<RecordKey, String>;

bool publicLink(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    !uri.hasQuery &&
    !uri.hasFragment;

bool isAddress(String category) =>
    category == 'subscription' || category == 'repository';

void _check(bool ok) {
  if (!ok) throw const FormatException('备份记录格式或标识无效');
}

String _text(Object? value) {
  _check(value is String && value.isNotEmpty && value.length <= 8192);
  return value as String;
}

int _integer(Object? value, [int min = 0, int max = 9007199254740991]) {
  _check(value is int && value >= min && value <= max);
  return value as int;
}

String _source(Object? value) {
  final source = _text(value);
  _check(
    source != 'local' &&
        RegExp(r'^(?:[\w.-]{1,64}|kazumi:[\w=-]+)$').hasMatch(source),
  );
  return source;
}

// 目录规则可能把详情地址嵌入作品、分集和人工映射的标识中。
String _identifier(Object? value) {
  final id = _text(value);
  _check(
    !id.contains(
      RegExp(
        r'[?#\\]|^[A-Za-z]:/|^/|(?:token|password|secret|signature)=',
        caseSensitive: false,
      ),
    ),
  );
  if (id.contains('://')) _check(publicLink(Uri.parse(id)));
  return id;
}

List _tuple(String key, int length) {
  final parts = jsonDecode(key);
  _check(parts is List && parts.length == length && jsonEncode(parts) == key);
  return parts as List;
}

bool _bangumi(String id) => RegExp(r'^bgm:[1-9]\d*$').hasMatch(id);

String _work(String key) {
  if (!_bangumi(key)) {
    final parts = _tuple(key, 2);
    _check(parts[0] != 'file');
    _source(parts[0]);
    _identifier(parts[1]);
  }
  return key;
}

String _episode(String key, {bool group = false, bool regular = false}) {
  final parts = _tuple(key, group ? 3 : 4);
  final work = _work(_text(parts[0]));
  _integer(parts[1], 1);
  _check(parts[2] == 'regular' || !regular && parts[2] == 'special');
  if (!group) _integer(parts[3], 1);
  return work;
}

String _resource(String key, {bool entry = false}) {
  final parts = _tuple(key, 3);
  if (entry) _check(parts[0] == 'entry');
  final source = _source(parts[entry ? 1 : 0]);
  _identifier(parts[2]);
  if (!entry) _identifier(parts[1]);
  return source;
}

// 只重建跨设备可用的身份字段，永远不从备份接收播放地址或离线文件标记。
Json _binding(Json data, String work) {
  final b = Binding(data);
  _check(!b.local && b.work == _work(work));
  if (b.kind == 'subject') {
    _check(
      _bangumi(work) &&
          b.source == '@bangumi' &&
          b.key == 'subject:${work.substring(4)}',
    );
  } else {
    _check(['regular', 'special', 'entry', 'unknown'].contains(b.kind));
    _check(_resource(b.resourceKey, entry: b.entry) == b.source);
    final parts = _tuple(b.resourceKey, 3);
    final series = parts[b.entry ? 2 : 1];
    _check(_bangumi(work) || jsonEncode([b.source, series]) == work);
    if (data['manualKey'] != null) {
      _check(
        _bangumi(work) &&
            data['manualKey'] == jsonEncode(['entry', b.source, series]),
      );
    }
    _check(b.season >= 1 && (b.entry || b.pending || b.number > 0));
  }
  return {
    'key': b.resourceKey,
    'source': b.source,
    'sourceName': _text(b.sourceName).replaceFirst(RegExp(r'^离线 · '), ''),
    'work': work,
    'title': _text(b.title),
    'kind': b.kind,
    'season': _integer(b.season),
    if (data['displaySeason'] != null)
      'displaySeason': _integer(data['displaySeason'], 1),
    'number': _integer(b.number),
    'cut': b.cut,
    if (b.year != null) 'year': b.year,
    if (b.pending) 'raw': _text(data['raw']),
    if (data['manualKey'] != null) 'manualKey': data['manualKey'],
  };
}

Object _portable(RecordKey key, dynamic value) {
  final id = key.id;
  if (!isAddress(key.category) &&
      key.category != 'preference' &&
      key.category != 'link') {
    _check(value is Json);
  }
  switch (key.category) {
    case 'favorite':
      return _binding(value, id);
    case 'watch':
      final work = _episode(id);
      final line = Binding(_binding(value['line'], work));
      _check(value['item'] == id && (line.pending || line.item == id));
      return {
        'item': id,
        'line': line.data,
        'position': _integer(value['position'], 0, 864000000),
        'duration': _integer(value['duration'], 0, 864000000),
        'done': value['done'] as bool,
      };
    case 'follow':
      final seen = value['firstSeen'] as Json;
      for (final entry in seen.entries) {
        _check(_episode(entry.key, regular: true) == id);
        _integer(entry.value);
      }
      final unread = List<String>.from(value['unread']);
      _check(unread.every(seen.containsKey));
      return {
        'work': _binding(value['work'], id),
        'notify': value['notify'] as bool,
        'firstSeen': seen,
        'unread': unread,
      };
    case 'preference':
      _episode(id, group: true);
      return _source(value);
    case 'playbackOptions':
      _episode(id, group: true);
      final options = PlaybackOptions.fromJson(value);
      _integer(options.intro, 0, 240);
      _integer(options.outro, 0, 240);
      return options.data;
    case 'danmakuStyle':
      _check(id == 'default');
      return CommentStyle.fromJson(value).data;
    case 'danmakuMatch':
      _episode(id);
      return {
        'id': _integer(value['id'], 1),
        'series': _text(value['series']),
        'episode': _text(value['episode']),
      };
    case 'link':
      _resource(id);
      _episode(_text(value));
      return value;
    case 'seriesLink':
      final source = _resource(id, entry: true);
      final origin = Uri.parse(_text(value['origin']));
      _check(publicLink(origin) && origin.origin == value['origin']);
      _check(value['source'] == source && _bangumi(_text(value['work'])));
      return {
        'work': value['work'],
        'source': source,
        'title': _text(value['title']),
        if (value['displaySeason'] != null)
          'displaySeason': _integer(value['displaySeason'], 1),
        'origin': origin.origin,
      };
    case 'subscription':
    case 'repository':
      final uri = Uri.parse(_text(value));
      _check(publicLink(uri) && uri.toString() == value);
      if (key.category == 'repository') {
        _check(id == value);
      } else {
        _source(id);
      }
      return value;
    default:
      throw const FormatException('备份包含未知记录');
  }
}

String _digest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

class BackupSnapshot {
  BackupSnapshot._(this.created, BackupRows rows, this.skipped)
    : rows = Map.unmodifiable(rows);

  final DateTime created;
  final BackupRows rows;
  final int skipped;

  factory BackupSnapshot.capture(
    BackupRows local, {
    Set<Uri> publicUrls = const {},
  }) {
    final rows = <RecordKey, String>{};
    for (final entry in local.entries) {
      try {
        _text(entry.key.id);
        final value = jsonDecode(entry.value);
        if (isAddress(entry.key.category) &&
            !publicUrls.contains(Uri.parse(value))) {
          continue;
        }
        rows[entry.key] = jsonEncode(_portable(entry.key, value));
      } on FormatException {
        // 本机文件、含私密参数的标识等仅留在当前设备。
        continue;
      } on TypeError {
        continue;
      }
    }
    return BackupSnapshot._(
      DateTime.now().toUtc(),
      rows,
      local.length - rows.length,
    );
  }

  List<int> encode() {
    final payload = {
      'format': 'StarVeil',
      'version': 1,
      'created': created.toIso8601String(),
      'records': [
        for (final row in rows.entries)
          [row.key.category, row.key.id, jsonDecode(row.value)],
      ],
    };
    final bytes = utf8.encode(
      jsonEncode({...payload, 'sha256': _digest(payload)}),
    );
    if (bytes.length > backupLimit) throw const FormatException('备份超过 8 MB');
    return bytes;
  }

  factory BackupSnapshot.decode(List<int> bytes) {
    if (bytes.length > backupLimit) throw const FormatException('备份超过 8 MB');
    try {
      final data = jsonDecode(utf8.decode(bytes)) as Json;
      if (data['format'] != 'StarVeil' ||
          data['version'] is! int ||
          data['version'] != 1) {
        throw const FormatException('不支持的备份格式或版本');
      }
      final hash = data.remove('sha256');
      if (hash != _digest(data)) throw const FormatException('备份校验失败');
      final date = DateTime.parse(data['created']);
      _check(date.isUtc && data.length == 4);
      final rows = <RecordKey, String>{};
      for (final row in data['records'] as List) {
        _check(row is List && row.length == 3);
        final key = (category: _text(row[0]), id: _text(row[1]));
        _check(!rows.containsKey(key));
        final clean = jsonEncode(_portable(key, row[2]));
        _check(clean == jsonEncode(row[2]));
        rows[key] = clean;
      }
      return BackupSnapshot._(date, rows, 0);
    } on FormatException {
      rethrow;
    } on TypeError {
      throw const FormatException('备份字段类型错误');
    } on StackOverflowError {
      throw const FormatException('备份结构过深');
    }
  }
}

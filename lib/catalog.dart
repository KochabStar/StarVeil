import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;

import 'selectors.dart';
import 'series_title.dart';

part 'rule_request.dart';
part 'rules.dart';

typedef Json = Map<String, dynamic>;

String requiredText(Json map, String field) {
  final value = map[field];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('缺少或无效的 $field');
  }
  return value.trim();
}

Uri https(String address) {
  final uri = Uri.parse(address);
  if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
    throw const FormatException('规则仅支持不含账号信息的 HTTPS 地址');
  }
  return uri;
}

String clock(Duration time) {
  final s = time.inSeconds;
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${s >= 3600 ? '${s ~/ 3600}:' : ''}${pad(s ~/ 60 % 60)}:${pad(s % 60)}';
}

class Source {
  Source._(this.data, this.id, this.name, this.search, this.items, [this.rule]);
  final CatalogRule? rule;
  String get type => rule == null
      ? 'JSON v1'
      : '${rule!.searchMode.toUpperCase()} → ${rule!.chapterMode.toUpperCase()}';
  Set<String> get domains => {
    if (rule != null) ...rule!.origins,
    ?rule?.frameOrigin,
    ?rule?.siteMediaOrigin,
    if (rule == null && search != null) Uri.parse(search!).origin,
    for (final b in items) Uri.parse(b.url).origin,
  };
  final Json data;
  final String id, name;
  final String? search;
  final List<Binding> items;

  static Source parse(String raw) {
    try {
      final data = jsonDecode(raw) as Json;
      final name = requiredText(data, 'name');
      if (data.containsKey('searchURL') ||
          data.containsKey('searchApiConfig')) {
        final rule = CatalogRule(data);
        final id = 'kazumi:${base64Url.encode(utf8.encode(name))}';
        return Source._(
          data,
          id,
          name,
          rule.prepareSearch('example').uri.toString(),
          [],
          rule,
        );
      }
      final id = requiredText(data, 'id');
      if (data['version'] != 1 ||
          !RegExp(r'^[\w.-]{1,64}$').hasMatch(id) ||
          id == 'local') {
        throw const FormatException('需要 version 1 和有效的来源 ID');
      }
      final search = data['search'] as String?;
      if (search != null) {
        if (!search.contains('{query}')) {
          throw const FormatException('缺少 {query}');
        }
        final a = https(search.replaceAll('{query}', 'example'));
        if (a.authority !=
            https(search.replaceAll('{query}', 'other')).authority) {
          throw const FormatException('搜索域名必须固定');
        }
      }
      final source = Source._(data, id, name, search, []);
      if (data['items'] != null) {
        source.items.addAll(source.decode(data['items']));
      }
      if (source.items.isEmpty && search == null) {
        throw const FormatException('缺少 items 或 search');
      }
      return source;
    } on FormatException {
      rethrow;
    } on TypeError {
      throw const FormatException('规则字段类型不匹配');
    }
  }

  List<Binding> decode(Object? list) {
    if (list is! List) throw const FormatException('需要分集数组');
    final seen = <String>{};
    return list.map((item) {
      final entry = Binding.fromRule(id, name, item as Json);
      if (!seen.add(entry.key)) throw const FormatException('分集 ID 重复');
      return entry;
    }).toList();
  }

  Future<List<Binding>> lookup(
    String query, {
    ReadRule read = readRule,
    RuleTrace? trace,
  }) async {
    if (search == null || query.trim().isEmpty) return [];
    if (rule != null) return rule!.search(this, query, read, trace: trace);
    final uri = https(
      search!.replaceAll('{query}', Uri.encodeQueryComponent(query)),
    );
    return decode(jsonDecode(await read(RuleRequest.get(uri))));
  }

  Future<List<Binding>> expand(
    Binding entry, {
    ReadRule read = readRule,
    RuleTrace? trace,
  }) async {
    if (entry.source != id || !entry.entry || rule == null) {
      throw const FormatException('条目与来源不匹配');
    }
    return rule!.chapters(this, entry, read, trace: trace);
  }
}

class Binding {
  Binding(this.data);
  final Json data;
  String get key => data['key'];
  String get source => data['source'];
  String get sourceName => data['sourceName'];
  String get work => data['work'];
  String get title => data['title'];
  String get url => data['url'];
  String get cut => data['cut'];
  int get season => data['season'];
  // 季度是进度、追更和线路偏好键的一部分。片名推断只用于展示，兼容旧记录。
  int get displaySeason =>
      data['displaySeason'] ??
      (season == 1 && source.startsWith('kazumi:')
          ? titleSeason(title)
          : null) ??
      season;
  int get number => data['number'];
  String get kind => data['kind'];
  int? get year => data['year'];
  bool get local => source == 'local';
  bool get offline => data['offline'] == true;
  String get resourceKey => data['originalKey'] ?? key;
  // 网络地址随会话过期，历史与收藏只保存条目身份。
  Json get snapshot => local
      ? data
      : ({...data}
          ..remove('url')
          ..remove('subtitleUrl')
          ..remove('localSubtitle')
          ..remove('comments'));
  bool get entry => kind == 'entry';
  String get routeName =>
      data['road'] == null ? sourceName : '$sourceName · ${data['road']}';
  bool get pending => kind == 'unknown';
  String get group => jsonEncode([work, season, kind]);
  String get item => pending ? key : jsonEncode([work, season, kind, number]);
  String get label => switch (kind) {
    'file' => '本地视频',
    'special' => '特别篇 $number',
    'unknown' => data['raw'],
    _ => '第 $displaySeason 季 · 第 $number 集',
  };
  List get comments => data['comments'] ?? const [];
  bool sameCut(Binding other) =>
      resourceKey == other.resourceKey && cut == other.cut ||
      cut.isNotEmpty && cut == other.cut;
  bool matches(String query) => '$title $label ${year ?? ''}'
      .replaceAll(' ', '')
      .toLowerCase()
      .contains(query.replaceAll(' ', '').toLowerCase());

  factory Binding.local(String path, String name) => Binding({
    'key': jsonEncode(['local', path]),
    'source': 'local',
    'sourceName': '本机文件',
    'work': jsonEncode(['file', path]),
    'title': name,
    'url': path,
    'kind': 'file',
    'cut': '',
    'season': 1,
    'number': 1,
  });

  factory Binding.fromRule(String source, String sourceName, Json row) {
    final id = requiredText(row, 'id');
    final series = requiredText(row, 'series');
    final title = requiredText(row, 'title');
    final url = https(requiredText(row, 'url'));
    final season = (row['season'] ?? 1) as int;
    final number = (row['episode'] ?? 0) as int;
    final year = row['year'] as int?;
    final kind =
        (row['kind'] ?? (number == 0 ? 'unknown' : 'regular')) as String;
    final cut = (row['cut'] as String?)?.trim() ?? '';
    final bgm = row['bangumi'] as int?;
    if (season < 1 ||
        number < 0 ||
        !['unknown', 'regular', 'special'].contains(kind) ||
        kind != 'unknown' && number == 0 ||
        bgm != null && bgm <= 0) {
      throw const FormatException('请检查季、集、类型及 Bangumi ID');
    }
    final comments = row['comments'] as List? ?? [];
    for (final c in comments) {
      if (c is! List ||
          c.length < 2 ||
          c.length > 4 ||
          c[0] is! int ||
          c[0] < 0 ||
          c[1] is! String ||
          (c.length > 2 && !const ['scroll', 'top', 'bottom'].contains(c[2])) ||
          (c.length > 3 && (c[3] is! int || c[3] < 0 || c[3] > 0xffffff))) {
        throw const FormatException('弹幕格式为 [毫秒, 文字]，可追加模式和十进制颜色');
      }
    }
    return Binding({
      'key': jsonEncode([source, series, id]),
      'source': source,
      'sourceName': sourceName,
      'work': bgm == null ? jsonEncode([source, series]) : 'bgm:$bgm',
      'title': title,
      'year': year,
      'url': url.toString(),
      if (row['subtitleUrl'] != null)
        'subtitleUrl': https(requiredText(row, 'subtitleUrl')).toString(),
      'season': season,
      'number': number,
      'kind': kind,
      'cut': cut,
      'raw': (row['raw'] as String?) ?? id,
      'comments': comments,
    });
  }
}

class Episode {
  Episode(this.info, this.lines);
  final Binding info;
  final List<Binding> lines;
  String get id => info.item;
}

// 只在同一已确认条目中回退，未知剪辑必须由用户选择。
List<Binding> candidates(
  Episode episode,
  Binding? previous,
  String? preferred,
) {
  final lines = episode.lines
      .where((b) => previous == null || b.sameCut(previous))
      .toList();
  int rank(Binding b) => b.offline
      ? -1
      : b.key == previous?.key
      ? 0
      : b.source == preferred
      ? 1
      : 2;
  lines.sort((a, b) => rank(a).compareTo(rank(b)));
  return lines;
}

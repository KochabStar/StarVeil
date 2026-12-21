import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/bangumi.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/discovery.dart';
import 'package:starveil/library.dart';
import 'package:starveil/series_match.dart';

import 'rules_test.dart' show fixture, results, details;

final subject = Subject.parse({
  'id': 37,
  'name_cn': '潮汐列车',
  'name': 'Ocean Train',
  'infobox': [
    {
      'key': '别名',
      'value': [
        {'v': '潮汐列車'},
        {'v': '潮汐列車'},
        ' 海边列车 ',
        null,
      ],
    },
  ],
})!;

class _SearchLibrary extends Library {
  _SearchLibrary() : super(sqlite3.openInMemory());
  bool offline = false;
  final queries = <(String, String)>[];
  @override
  Future<List<Binding>> searchSource(
    Source s,
    String query, {
    ReadRule read = readRule,
  }) {
    queries.add((s.id, query));
    if (offline) throw const SocketException('offline');
    return super.searchSource(
      s,
      query,
      read: (_) async => results
          .replaceFirst('潮汐列车', '潮汐列车 第三季')
          .replaceFirst('data-bangumi="37"', ''),
    );
  }
}

void main() {
  test('原名、简繁别名和全半角适配，保存资料后仍能匹配', () {
    final titles = SeriesTitles(subject.reference);
    expect(titles.names, ['潮汐列车', 'Ocean Train', '潮汐列車', '海边列车']);
    for (final name in ['ＯＣＥＡＮ-Train', '潮汐 · 列车', '潮汐列車', '海边列车']) {
      expect(titles.matches(name), isTrue, reason: name);
    }
    for (final name in ['潮汐列车 OVA', '潮汐列车2', '潮汐列车 剧场版', '潮汐', '潮汐列车!']) {
      expect(titles.matches(name), isFalse, reason: name);
    }
    expect(titles.rank('潮汐列车 第三季'), greaterThan(titles.rank('远星')));
  });

  test('季度等价写法可以匹配，不用缺少季度的别名合并前作', () {
    final titles = SeriesTitles(
      Subject.parse({...subject.json, 'name_cn': '潮汐列车 第二季'})!.reference,
    );
    for (final name in ['潮汐列车Season 2', '潮汐列车S02', '潮汐列车2', '潮汐列车第2期']) {
      expect(titles.matches(name), isTrue, reason: name);
    }
    for (final name in ['潮汐列车', '潮汐列车第一季', 'Ocean Train', '潮汐列车2特别篇']) {
      expect(titles.matches(name), isFalse, reason: name);
    }
  });

  test('片名补全显示季度，保留同一条目的进度、分组和特别篇标签', () async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final s = fixture('xpath');
    lib.install(s);
    final ref = Subject.parse({...subject.json, 'name_cn': '潮汐列车 第二季'})!
        .reference;
    Future<String> read(RuleRequest r) async => r.uri.path == '/search'
        ? results.replaceFirst('潮汐列车', '潮汐列车2')
        : details;
    final entry = (await s.lookup('潮汐列车', read: read)).first;
    final old = Binding(
      {...(await s.expand(entry, read: read)).first.data, 'work': ref.work}
        ..remove('displaySeason'),
    );
    lib.record(
      Watch(
        old.item,
        old,
        const Duration(minutes: 5),
        const Duration(minutes: 24),
        false,
      ),
    );
    expect((await lib.findEpisodes(ref, read: read)).matched, 5);
    final eps = lib.episodes(ref);
    expect(eps.length, 3);
    expect(eps.first.info.label, '第 2 季 · 第 1 集');
    expect(eps.first.info.group, old.group);
    expect(eps.first.id, old.item);
    expect(lib.history[eps.first.id]!.position, const Duration(minutes: 5));
    expect(eps.last.info.label, '特别篇 1');
    expect(await lib.refresh(eps.first.info, read: read), isTrue);
    expect(lib.episodes(ref)[1].info.label, '第 2 季 · 第 2 集');
  });

  test('从站点直接加载时兼容旧记录，显式季度优先于标题', () async {
    for (final declared in [null, 1, 3]) {
      final s = Source.parse(
        jsonEncode({...fixture('xpath').data, 'season': ?declared}),
      );
      final hit = (await s.lookup(
        '潮汐列车',
        read: (_) async => results.replaceFirst('潮汐列车', '潮汐列车 第２期'),
      )).first;
      final first = (await s.expand(hit, read: (_) async => details)).first;
      expect(first.label, '第 ${declared ?? 2} 季 · 第 1 集');
      if (declared == null) {
        expect(
          Binding(first.snapshot..remove('displaySeason')).displaySeason,
          2,
        );
      }
    }
  });

  testWidgets('所有来源断网时提示检查网络，不误报关键词无匹配', (tester) async {
    final lib = _SearchLibrary()..offline = true;
    addTearDown(lib.dispose);
    lib.install(fixture('xpath'));
    lib.install(fixture('css'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EpisodeLookup(
            lib,
            subject.reference,
            onPlay: () => fail('离线不播放'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('查找来源并播放'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 个来源 · 网络连接失败'), findsOneWidget);
    expect(find.textContaining('未找到匹配资源'), findsNothing);
  });

  test('站点未提供 ID 时自动展开唯一同名条目，保留其他候选，不写手动关联', () async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    lib.install(fixture('xpath'));
    final pending = <Binding>[];
    final result = await lib.findEpisodes(
      subject.reference,
      read: (r) async => r.uri.path == '/search' ? results : details,
      onCandidate: pending.add,
    );
    expect(result, (matched: 5, failures: 0));
    expect(pending.single.title, '远星');
    expect(lib.episodes(subject.reference).first.lines.length, 2);
    expect(lib.seriesLinks, isEmpty);
  });

  test('其他 ID 不参与自动匹配，同一站点有明确 ID 时优先采用', () async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    lib.install(fixture('css'));
    final pages = <String>[];
    var page = results.replaceFirst('37', '38');
    Future<String> read(RuleRequest r) async {
      if (r.uri.path == '/search') return page;
      pages.add(r.uri.path);
      return details;
    }

    expect((await lib.findEpisodes(subject.reference, read: read)).matched, 0);
    page = results.replaceFirst('远星', '潮汐列车');
    expect((await lib.findEpisodes(subject.reference, read: read)).matched, 5);
    expect(pages, ['/a']);
  });

  test('规则指定其他季度时不加载，同名展开失败可手动重试', () async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final s = fixture('xpath');
    lib.install(Source.parse(jsonEncode({...s.data, 'season': 2})));
    final pending = <Binding>[];
    var detailRequests = 0;
    Future<String> read(RuleRequest r) async {
      if (r.uri.path == '/search') return results;
      detailRequests++;
      return '<html></html>';
    }

    Future<({int matched, int failures})> search() => lib.findEpisodes(
      subject.reference,
      read: read,
      onCandidate: pending.add,
    );
    expect(await search(), (matched: 0, failures: 0));
    expect(detailRequests, 0);
    expect(pending.length, 2);
    lib.install(s);
    pending.clear();
    expect(await search(), (matched: 0, failures: 1));
    expect(detailRequests, 1);
    expect(pending.first.title, subject.title);
    expect(lib.seriesLinks, isEmpty);
  });

  test('有手动关联时使用站点原名重搜，优先于另一个同名条目', () async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final s = fixture('xpath');
    lib.install(s);
    final other = (await s.lookup('远星', read: (_) async => results)).last;
    expect(
      await lib.linkSeries(
        subject.reference,
        other,
        read: (_) async => details,
      ),
      isTrue,
    );
    lib.remote.clear();
    final result = await lib.findEpisodes(
      subject.reference,
      read: (r) async {
        if (r.uri.path == '/search') {
          expect(r.uri.queryParameters['keyword'], '远星');
          return results;
        }
        expect(r.uri.path, '/b');
        return details;
      },
    );
    expect(result.matched, 5);
    expect(lib.remote.values.first.data['manualKey'], other.key);
  });

  test('空搜索只重试一次，按原名命中，换词不扩大站点范围或误认任意关键词', () async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final s = fixture('xpath');
    lib.install(s);
    lib.install(fixture('css'));
    final queries = <String>[];
    Future<String> read(RuleRequest r) async {
      if (r.uri.path != '/search') return details;
      final query = r.uri.queryParameters['keyword']!;
      queries.add(query);
      return query == subject.title ? '' : results.replaceFirst('潮汐列车', query);
    }

    final ref = subject.reference;
    expect((await lib.findEpisodes(ref, read: read, onlySource: s)).matched, 5);
    expect(queries, ['潮汐列车', 'Ocean Train']);
    final result = await lib.findEpisodes(
      ref,
      read: read,
      onlySource: s,
      keyword: ' 列车 ',
    );
    expect(result.matched, 0);
    expect(queries, ['潮汐列车', 'Ocean Train', '列车']);
    expect(lib.episodes(ref), isNotEmpty);
  });

  testWidgets('已有线路仍可查看候选，切换站点重搜只更新选中来源', (tester) async {
    final lib = _SearchLibrary();
    addTearDown(lib.dispose);
    final a = fixture('xpath'), b = fixture('css');
    lib.install(a);
    lib.install(b);
    await lib.findEpisodes(
      subject.reference,
      onlySource: a,
      lookup: (s, q) => s.lookup(q, read: (_) async => results),
      read: (_) async => details,
    );
    expect(lib.episodes(subject.reference), isNotEmpty);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              EpisodeLookup(
                lib,
                subject.reference,
                onPlay: () => fail('未确认不播放'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('查找来源并播放'));
    await tester.pumpAndSettle();
    expect(find.text('潮汐列车 第三季'), findsNWidgets(2));
    await tester.tap(find.text('换词搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<Source>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(b.name).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('潮汐列車'));
    await tester.pumpAndSettle();
    expect(lib.queries, [
      (a.id, subject.title),
      (b.id, subject.title),
      (b.id, '潮汐列車'),
    ]);
    expect(find.text('潮汐列车 第三季'), findsNWidgets(2));
  });
}

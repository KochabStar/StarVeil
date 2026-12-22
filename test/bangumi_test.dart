import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/bangumi.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';

const sample = <String, dynamic>{
  'id': 37,
  'type': 2,
  'name': 'Ocean Train',
  'name_cn': '潮汐列车',
  'date': '2026-04-03',
  'eps': 12,
  'summary': '沿海列车的最后一班车。',
  'rating': {'rank': 13, 'score': 8.7},
};

void main() {
  test('兼容旧日历，优先中文，忽略空标题、非动画与重复条目', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    final api = Bangumi(
      db,
      request: (uri, body) async {
        expect(uri.toString(), 'https://api.bgm.tv/calendar');
        expect(body, isNull);
        return [
          {
            'weekday': {'id': 1},
            'items': [
              {
                'id': 5,
                'name': '原名',
                'name_cn': '',
                'air_date': '2021-09-01',
                'rank': 45,
                'eps_count': 10,
                'images': {'common': 'http://lain.bgm.tv/pic/5.jpg'},
              },
              sample,
              sample,
              {'id': 9},
              {...sample, 'id': 8, 'type': 1},
              {...sample, 'id': 7, 'nsfw': true},
              null,
            ],
          },
        ];
      },
    );
    final monday = (await api.calendar()).data[1]!;
    expect(monday.map((s) => s.title), ['原名', '潮汐列车']);
    expect(monday.first.cover, 'https://lain.bgm.tv/pic/5.jpg');
    expect(monday.first.rank, 45);
    expect(monday.first.episodes, 10);
    expect(monday.first.reference.year, 2021);
    expect(monday.last.rating, '8.7');
    expect(monday.last.rank, 13);
  });
  test('榜单使用动画排名，缓存命中不访问网络，刷新失败保留上次资料', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    var count = 0;
    final api = Bangumi(
      db,
      request: (uri, body) async {
        expect(uri.path, '/v0/subjects');
        expect(uri.queryParameters['type'], '2');
        expect(uri.queryParameters['sort'], 'rank');
        if (++count > 1) throw const SocketException('offline');
        return {
          'data': [sample],
        };
      },
    );
    expect((await api.ranking()).data.single.id, 37);
    expect((await api.ranking()).offline, false);
    expect(count, 1);
    final fallback = await api.ranking(refresh: true);
    expect(fallback.offline, true);
    expect(fallback.data.single.id, 37);
    expect(count, 2);
  });
  test('仅提交非空搜索，详情校验 ID，搜索和无痕阅读不写库', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    int count = 0;
    final api = Bangumi(
      db,
      request: (uri, body) async {
        count++;
        if (body == null) return sample;
        expect(uri.path, '/v0/search/subjects');
        expect(body['keyword'], '潮汐');
        expect(body['filter'], {
          'type': [2],
        });
        return {
          'data': [sample],
        };
      },
    );
    expect(await api.search('  '), isEmpty);
    expect(count, 0);
    expect((await api.search(' 潮汐 ')).single.title, '潮汐列车');
    await api.subject(37, persist: false);
    await expectLater(api.subject(38), throwsFormatException);
    expect(db.select('SELECT * FROM bangumi_cache'), isEmpty);
  });
  test('纯资料收藏无播放地址，同名不同 ID 不串片，匹配来源停用后保留收藏', () {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final ref = Subject.parse(sample)!.reference;
    lib.favorite(ref);
    expect(lib.episodes(ref), isEmpty);
    expect(lib.history, isEmpty);
    lib.install(
      Source.parse(
        jsonEncode({
          'version': 1,
          'id': 'online',
          'name': '示例',
          'items': [
            for (final id in [37, 38])
              {
                'series': 's$id',
                'id': 'ep1',
                'title': '潮汐列车',
                'episode': 1,
                'bangumi': id,
                'url': 'https://example.org/$id.mp4',
              },
          ],
        }),
      ),
    );
    expect(lib.works.length, 2);
    expect(
      lib.episodes(ref).single.lines.single.url,
      'https://example.org/37.mp4',
    );
    lib.enable('online', false);
    expect(lib.episodes(ref), isEmpty);
    expect(lib.favorites.keys, ['bgm:37']);
  });
  test('只查启用来源，精确关联 ID，部分失败不丢失正确的线路', () async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    for (final id in ['a', 'b', 'c']) {
      lib.install(
        Source.parse(
          jsonEncode({
            'id': id,
            'version': 1,
            'name': id,
            'search': 'https://example.org/?q={query}',
          }),
        ),
      );
    }
    lib.enable('c', false);
    final ref = Subject.parse(sample)!.reference;
    final calls = <String>[];
    final result = await lib.findEpisodes(
      ref,
      lookup: (source, title) async {
        expect(title, ref.title);
        calls.add(source.id);
        if (source.id == 'b') throw const SocketException('offline');
        return source.decode([
          for (final id in [37, 38])
            {
              'id': 'ep1',
              'series': 's$id',
              'bangumi': id,
              'title': title,
              'episode': 1,
              'url': 'https://example.org/$id.mp4',
            },
        ]);
      },
    );
    expect(calls, ['a', 'b']);
    expect(result, (matched: 1, failures: 1));
    expect(lib.remote.length, 1);
    expect(lib.episodes(ref).single.lines.single.work, 'bgm:37');
  });

  for (final width in [360.0, 1280.0]) {
    testWidgets('按需访问日历、榜单、详情与收藏，宽度 $width', (tester) async {
      tester.view.physicalSize = Size(width, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requests = <String>[];
      final lib = Library(
        sqlite3.openInMemory(),
        bangumiRequest: (uri, body) async {
          requests.add(uri.path);
          if (uri.path == '/calendar') {
            return [
              {
                'weekday': {'id': DateTime.now().weekday},
                'items': [sample],
              },
            ];
          }
          if (uri.path == '/v0/subjects/37') return sample;
          return {
            'data': [sample],
          };
        },
      );
      addTearDown(lib.dispose);
      await tester.pumpWidget(StarVeil(lib));
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      await tester.tap(find.text('今日放送'));
      await tester.pumpAndSettle();
      expect(find.text('潮汐列车'), findsOneWidget);
      expect(find.text('仅资料'), findsOneWidget);
      await tester.tap(find.text('热门排行'));
      await tester.pumpAndSettle();
      expect(find.text('#13'), findsOneWidget);
      await tester.tap(find.text('潮汐列车'));
      await tester.pumpAndSettle();
      expect(find.text(sample['summary'] as String), findsOneWidget);
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(lib.favorites.containsKey('bgm:37'), true);
      expect(requests, ['/calendar', '/v0/subjects', '/v0/subjects/37']);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('本机搜索不访问 Bangumi，晚到的旧结果不能覆盖新查询', (tester) async {
    final old = Completer<Object?>();
    int requests = 0;
    final lib = Library(
      sqlite3.openInMemory(),
      bangumiRequest: (uri, body) async {
        requests++;
        if (body?['keyword'] == '旧番') return old.future;
        return {
          'data': [sample],
        };
      },
    );
    addTearDown(lib.dispose);
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('仅搜索本机记录'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '旧番');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(requests, 0);
    expect(find.text('用当前关键词搜索 Bangumi'), findsNothing);
    await tester.tap(find.text('仅搜索本机记录'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('用当前关键词搜索 Bangumi'));
    await tester.pumpAndSettle();
    for (final query in ['旧番', '潮汐']) {
      await tester.enterText(find.byType(TextField).last, query);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
    }
    old.complete({
      'data': [
        {...sample, 'name_cn': '旧番'},
      ],
    });
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(find.text('潮汐列车'), findsOneWidget);
    expect(find.text('旧番'), findsNothing);
  });
}

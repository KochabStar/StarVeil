import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';

Source source(
  String id, {
  String cut = 'tv',
  int? bgm = 123,
  List<int> nums = const [1, 2, 3],
  String kind = 'regular',
}) => Source.parse(
  jsonEncode({
    'id': id,
    'name': '来源 $id',
    'version': 1,
    'items': [
      for (final n in nums)
        {
          'id': 'ep$n',
          'title': '潮汐列车',
          'series': 'train',
          'episode': n,
          'cut': cut,
          'bangumi': bgm,
          'kind': kind,
          'url': 'https://example.org/$id/$n.mp4',
        },
    ],
  }),
);
Watch watch(Binding b, {int seconds = 510, bool done = false}) => Watch(
  b.item,
  b,
  Duration(seconds: seconds),
  const Duration(minutes: 24),
  done,
);

void main() {
  late Library lib;
  setUp(() => lib = Library(sqlite3.openInMemory()));
  tearDown(() => lib.dispose());
  test('示例目录含同版线路、正片、特别篇和待核对条目', () {
    final demo = Source.parse(File('examples/source.json').readAsStringSync());
    lib.install(demo);
    expect(lib.works.length, 1);
    final eps = lib.episodes(lib.works.single);
    expect(eps.length, 3);
    expect(eps.first.lines.length, 2);
    expect(eps.first.lines.first.comments.length, 2);
    expect(demo.items.last.pending, true);
    expect(eps.last.info.kind, 'special');
  });

  test('历史与收藏不落盘网络播放地址，仍保留本地路径', () {
    final b = source('a').items.first;
    lib.record(watch(b));
    lib.favorite(b);
    final rows = lib.db.select('SELECT data FROM library');
    expect(rows.length, 2);
    for (final row in rows) {
      expect(row['data'], isNot(contains('https://')));
    }
    expect(Binding.local('sample.mp4', '样片').snapshot['url'], 'sample.mp4');
  });

  test('拒绝格式错误、脚本、本地路径及重复分集键', () {
    final s = source('a');
    for (final raw in [
      '{}',
      '[]',
      '{"version":1,"id":"script","name":"a","script":"invalid"}',
      jsonEncode(s.data).replaceAll('https://', 'file:///'),
      jsonEncode(s.data).replaceAll('ep2', 'ep1'),
    ]) {
      expect(() => Source.parse(raw), throwsFormatException);
    }
  });
  test('同名不等于同作品，明确外部 ID 才归并', () {
    lib.install(source('a'));
    lib.install(source('b'));
    lib.install(source('c', bgm: null));
    lib.install(source('d', bgm: null));
    expect(lib.works.length, 3);
  });
  test('分集不按数组位置匹配，特别篇隔离，同剪辑才可回退', () {
    final a = source('a');
    lib.install(a);
    lib.install(source('b', nums: [1, 3]));
    lib.install(source('c', cut: 'extended'));
    lib.install(source('d', cut: ''));
    lib.install(source('sp', kind: 'special', nums: [1]));
    final episodes = lib.episodes(a.items.first);
    expect(episodes.length, 4);
    expect(episodes.last.info.kind, 'special');
    expect(candidates(episodes[1], a.items[1], 'b').map((b) => b.source), [
      'a',
    ]);
    expect(candidates(episodes[2], a.items[2], null).map((b) => b.source), [
      'a',
      'b',
    ]);
    lib.enable('a', false);
    expect(
      candidates(
        lib.episodes(a.items.first)[2],
        a.items[2],
        null,
      ).single.source,
      'b',
    );
  });
  test('未识别集可手工绑定和撤销，原有历史不变', () {
    final a = source('a'), u = source('u', kind: 'unknown', nums: [0]);
    lib.install(a);
    lib.install(u);
    final b = a.items.first;
    lib.record(watch(b));
    lib.bind(u.items.single, b);
    expect(lib.episodes(b).first.lines.length, 2);
    lib.bind(u.items.single, null);
    expect(lib.episodes(b).first.lines.length, 1);
    expect(lib.resume()!.position.inSeconds, 510);
  });
  test('无痕与无效零值不覆盖进度，收藏独立，已看移出续播', () {
    final b = source('a').items.first;
    lib.record(watch(b));
    lib.record(watch(b, seconds: 0));
    lib.privacy(true);
    lib.record(watch(b, seconds: 15), remember: true);
    lib.favorite(b);
    expect(lib.preferred, isEmpty);
    expect(lib.resume()!.position.inSeconds, 510);
    expect(lib.favorites.length, 1);
    lib.privacy(false);
    lib.record(watch(b, done: true));
    expect(lib.resume(), isNull);
    expect(lib.recent.single.done, true);
  });
  test('关闭数据库后重新打开，恢复位置、来源和线路偏好', () {
    Directory('build').createSync();
    final path = 'build/test-${DateTime.now().microsecondsSinceEpoch}.db';
    final a = source('a'), b = source('b');
    final writer = Library(sqlite3.open(path));
    writer.install(a);
    writer.install(b);
    writer.record(watch(a.items.last), remember: true);
    writer.enable('a', false);
    writer.dispose();
    final reader = Library(sqlite3.open(path));
    addTearDown(reader.dispose);
    expect(reader.resume()!.position.inMilliseconds, 510000);
    expect(reader.preferred[a.items.last.group], 'a');
    expect(reader.episodes(a.items.last).last.lines.single.source, 'b');
  });
  for (final width in [360.0, 1280.0]) {
    testWidgets('空首页、片库与搜索在 $width 宽度可用', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(StarVeil(lib));
      await tester.pumpAndSettle();
      expect(find.text('打开文件'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final s = source('a');
      lib.install(s);
      lib.record(watch(s.items.last));
      await tester.pumpAndSettle();
      expect(find.text('继续观看'), findsOneWidget);
      await tester.tap(find.text('查看详情'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(lib.favorites.length, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('片库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('历史'));
      await tester.pumpAndSettle();
      expect(find.textContaining('08:30'), findsOneWidget);
      await tester.tap(find.text('搜索'));
      await tester.pumpAndSettle();
      expect(find.text('潮汐列车'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

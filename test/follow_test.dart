import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/bangumi.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';

import 'starveil_test.dart' show source, watch;

const subject = {'id': 123, 'name': '潮汐列车'};
final ref = Subject.parse(subject)!.reference;

List<Json> calendar() => [
  {
    'weekday': {'id': DateTime.now().weekday},
    'items': [subject],
  },
];

void main() {
  test('追更独立于收藏和历史，已有正片不补发提醒，补集和跨季可识别', () {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    lib.setFollowing(Binding.local('one.mp4', '本地'), true);
    expect(lib.follows, isEmpty);
    final first = source('a', nums: [1, 3]);
    lib.install(first);
    lib.setFollowing(first.items.first, true);
    expect(lib.favorites, isEmpty);
    expect(lib.followStatuses.single.remind, isFalse);
    final saved = lib.db
        .select("SELECT data FROM library WHERE category='follow'")
        .single;
    expect(saved['data'], isNot(contains('https://')));
    lib.install(source('b', nums: [1, 2]));
    lib.install(source('sp', kind: 'special'));
    lib.install(source('unknown', kind: 'unknown', nums: [0]));
    lib.install(source('other', bgm: 999));
    final next = source('second', nums: [1]).data;
    next['items'].single['season'] = 2;
    lib.install(Source.parse(jsonEncode(next)));
    final status = lib.followStatuses.single;
    expect(status.available, 4);
    expect(status.unwatched, 4);
    expect(
      status.updates.map((b) => b.label),
      unorderedEquals(['第 1 季 · 第 2 集', '第 2 季 · 第 1 集']),
    );
    lib.favorite(ref);
    lib.record(watch(first.items.first));
    lib.setFollowing(ref, false);
    expect(lib.follows, isEmpty);
    expect(lib.favorites, contains(ref.work));
    expect(lib.history, hasLength(1));
  });

  test('来源停用、回退、重启与已读不改变观看进度或重复提醒', () async {
    final dir = await Directory('build').createTemp('follow-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/library.db';
    final lib = Library(sqlite3.open(path));
    lib.setFollowing(ref, true);
    lib.install(source('a', nums: [1]));
    lib.enable('a', false);
    expect(lib.followStatuses.single.available, 0);
    expect(lib.followStatuses.single.remind, isFalse);
    lib.install(source('a', nums: [1, 2]));
    expect(lib.follows[ref.work]!.firstSeen, hasLength(1));
    lib.enable('a', true);
    final seen = lib.follows[ref.work]!.firstSeen;
    expect(seen, hasLength(2));
    lib.dispose();

    final restored = Library(sqlite3.open(path));
    addTearDown(restored.dispose);
    expect(restored.followStatuses.single.updates, hasLength(2));
    restored.markUpdatesRead(ref.work);
    expect(restored.history, isEmpty);
    restored.rollback('a');
    restored.rollback('a');
    restored.enable('a', false);
    restored.enable('a', true);
    expect(restored.followStatuses.single.remind, isFalse);
    expect(restored.follows[ref.work]!.firstSeen, seen);
    expect(restored.followStatuses.single.unwatched, 2);
  });

  test('关闭提醒时继续统计进度，无痕观看不会消除新集提醒', () {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    lib.setFollowing(ref, true);
    lib.setNotifications(ref.work, false);
    lib.install(source('a', nums: [1]));
    lib.setNotifications(ref.work, true);
    expect(lib.followStatuses.single.remind, isFalse);
    final updated = source('a');
    lib.install(updated);
    lib.privacy(true);
    lib.record(watch(updated.items[1]));
    expect(lib.followStatuses.single.updates, hasLength(2));
    lib.privacy(false);
    lib.record(watch(updated.items[1]));
    lib.record(watch(updated.items.last, done: true));
    final status = lib.followStatuses.single;
    expect(status.remind, isFalse);
    expect(status.unwatched, 1);
    expect(status.inProgress, 1);
    expect(status.available, 3);
  });

  test('在线分集按作品匹配，失败保留旧目录，无痕查找不写入新集', () async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    lib.setFollowing(ref, true);
    lib.install(
      Source.parse(
        jsonEncode({
          'version': 1,
          'name': '在线',
          'id': 'online',
          'search': 'https://example.org/?q={query}',
        }),
      ),
    );
    Future<String> read(RuleRequest _) async => jsonEncode([
      ...source('a', nums: [1]).data['items'],
      ...source('b', bgm: 999, nums: [2]).data['items'],
    ]);
    lib.privacy(true);
    await lib.findEpisodes(ref, read: read);
    expect(lib.follows[ref.work]!.firstSeen, isEmpty);
    lib.privacy(false);
    await lib.findEpisodes(ref, read: read);
    final ep = lib.followStatuses.single.updates.single;
    expect(ep.number, 1);
    expect(
      await lib.refresh(
        ep,
        read: (_) async => throw const SocketException('offline'),
      ),
      isFalse,
    );
    expect(lib.followStatuses.single.available, 1);
    lib.markUpdatesRead(ref.work);
    expect(await lib.refresh(ep, read: read), isTrue);
    expect(lib.followStatuses.single.remind, isFalse);
    await lib.findEpisodes(
      ref,
      read: (_) async => jsonEncode(source('a', nums: [3]).data['items']),
    );
    final replaced = lib.followStatuses.single;
    expect(replaced.available, 1);
    expect(replaced.updates.single.number, 3);
    expect(replaced.lastUpdate, greaterThan(0));
  });

  test('重启读取缓存时排除尚未首播的作品，保留每部作品的提醒开关', () async {
    final dir = await Directory('build').createTemp('follow-calendar-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/library.db';
    const future = {'name': '新作', 'id': 777, 'air_date': '2999-12-31'};
    final lib = Library(
      sqlite3.open(path),
      bangumiRequest: (_, _) async => [
        {
          ...calendar().single,
          'items': [subject, future],
        },
      ],
    );
    lib.setFollowing(ref, true);
    lib.setFollowing(Subject.parse(future)!.reference, true);
    lib.setNotifications(ref.work, false);
    await lib.loadCalendar();
    lib.dispose();
    final reader = Library(sqlite3.open(path));
    addTearDown(reader.dispose);
    expect(
      reader.followStatuses.singleWhere((s) => s.today).follow.id,
      ref.work,
    );
    expect(reader.followStatuses.any((s) => s.remind), isFalse);
    reader.setNotifications(ref.work, true);
    expect(reader.followStatuses.singleWhere((s) => s.remind).updates, isEmpty);
  });

  test('只按有效放送表和作品 ID 提醒，不推断资源，不在启动时访问网络', () async {
    var requests = 0;
    final lib = Library(
      sqlite3.openInMemory(),
      bangumiRequest: (uri, _) async {
        requests++;
        return calendar();
      },
    );
    addTearDown(lib.dispose);
    lib.setFollowing(ref, true);
    lib.setFollowing(Subject.parse({...subject, 'id': 888})!.reference, true);
    expect(lib.followStatuses.any((s) => s.remind), isFalse);
    expect(requests, 0);
    lib.privacy(true);
    await lib.loadCalendar();
    expect(lib.followStatuses.any((s) => s.today), isFalse);
    lib.privacy(false);
    await lib.loadCalendar();
    final today = lib.followStatuses.singleWhere((s) => s.remind);
    expect(today.available, 0);
    expect(today.today, isTrue);
    expect(
      lib.bangumi.scheduleAt(DateTime.now().add(const Duration(hours: 3))),
      isNull,
    );
    lib.setNotifications(ref.work, false);
    expect(lib.followStatuses.any((s) => s.remind), isFalse);
    expect(requests, 2);
  });

  for (final width in [360.0, 1280.0]) {
    testWidgets('从资料追更、切换提醒、查看新集并标为已读，宽度 $width', (tester) async {
      tester.view.physicalSize = Size(width, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requests = <String>[];
      final lib = Library(
        sqlite3.openInMemory(),
        bangumiRequest: (uri, _) async {
          requests.add(uri.path);
          return uri.path == '/calendar' ? calendar() : subject;
        },
      );
      addTearDown(lib.dispose);
      await tester.pumpWidget(StarVeil(lib));
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('新番时间表'));
      await tap(find.text('潮汐列车'));
      await tap(find.text('追更'));
      expect(find.text('已追更'), findsOneWidget);
      expect(lib.favorites, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('今日播出'), findsOneWidget);
      expect(find.text('暂无正片资源'), findsOneWidget);
      await tap(find.byTooltip('关闭首页提醒'));
      expect(find.text('追更提醒'), findsNothing);
      await tap(find.text('片库'));
      await tap(find.text('追更'));
      await tap(find.byTooltip('开启首页提醒'));
      lib.install(source('a', nums: [2]));
      await tester.pumpAndSettle();
      expect(find.textContaining('新增 第 1 季 · 第 2 集'), findsOneWidget);
      await tap(find.text('潮汐列车'));
      expect(find.textContaining('新集 · 1 条线路'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(find.text('标为已读'));
      expect(find.textContaining('新增'), findsNothing);
      expect(find.textContaining('尚未观看 1 集'), findsOneWidget);
      expect(lib.history, isEmpty);
      expect(requests, ['/calendar', '/v0/subjects/123']);
      expect(tester.takeException(), isNull);
    });
  }
}

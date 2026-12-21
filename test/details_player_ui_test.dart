import 'dart:convert';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/bangumi.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';
import 'package:starveil/placeholder_card.dart';
import 'package:starveil/theme.dart';

void main() {
  test('Subject 解析并持久化评分人数、1-10 评分分布与标签', () {
    final subject = Subject.parse({
      'id': 400123,
      'type': 2,
      'name': 'FX Senshi Kurumi-chan',
      'name_cn': 'FX战士久留美',
      'date': '2026-10-01',
      'summary': '大学生福贺久留美踏入外汇保证金交易世界的故事。',
      'eps': 12,
      'rating': {
        'rank': 3893,
        'score': 6.7,
        'total': 21983,
        'count': {
          '1': 100,
          '2': 120,
          '3': 200,
          '4': 400,
          '5': 1200,
          '6': 6000,
          '7': 9800,
          '8': 3200,
          '9': 600,
          '10': 363,
        },
      },
      'tags': [
        {'name': '2026年10月', 'count': 1322},
        {'name': '漫画改', 'count': 1311},
        {'name': '漫画改', 'count': 999},
      ],
    });
    expect(subject, isNotNull);
    expect(subject!.ratingTotal, 21983);
    expect(subject.ratingCounts, hasLength(10));
    expect(subject.ratingCounts[6], 9800);
    expect(subject.tags.map((t) => '${t.name}:${t.count}'), [
      '2026年10月:1322',
      '漫画改:1311',
    ]);
    final restored = Subject.parse(subject.json);
    expect(restored?.ratingTotal, 21983);
    expect(restored?.ratingCounts, subject.ratingCounts);
    expect(restored?.tags.length, 2);
  });

  for (final size in [const Size(1280, 800), const Size(360, 760)]) {
    testWidgets('详情页展示头图信息、评分透视、简介标签与分集切换（${size.width.round()}px）', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final subject = Subject.parse({
        'id': 400123,
        'type': 2,
        'name': 'FX Senshi Kurumi-chan',
        'name_cn': 'FX战士久留美',
        'date': '2026-10-01',
        'summary': '大学生福贺久留美踏入外汇保证金交易世界的故事。',
        'eps': 12,
        'rating': {
          'rank': 3893,
          'score': 6.7,
          'total': 21983,
          'count': {
            '1': 10,
            '2': 20,
            '3': 30,
            '4': 40,
            '5': 120,
            '6': 600,
            '7': 980,
            '8': 320,
            '9': 60,
            '10': 36,
          },
        },
        'tags': [
          {'name': '2026年10月', 'count': 1322},
          {'name': '漫画改', 'count': 1311},
        ],
      })!;
      final lib = Library(
        sqlite3.openInMemory(),
        bangumiRequest: (_, _) async => subject.json,
      );
      addTearDown(lib.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(dark: true),
          home: Details(lib, subject.reference, online: subject),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('FX战士久留美'), findsOneWidget);
      expect(find.text('2026-10-01'), findsOneWidget);
      expect(find.text('21983 人评分:'), findsOneWidget);
      expect(find.text('#3893'), findsOneWidget);
      expect(find.text('简介'), findsOneWidget);
      expect(find.text('标签'), findsOneWidget);
      expect(find.text('2026年10月'), findsOneWidget);
      expect(find.text('1322'), findsOneWidget);
      final vertical = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(
        find.text('评分透视:'),
        120,
        scrollable: vertical,
      );
      expect(find.text('评分透视:'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选集'));
      await tester.pumpAndSettle();
      expect(find.text('标签'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in [const Size(1280, 800), const Size(360, 760)]) {
    testWidgets('首页展示发现入口、续播横幅进度与海报角标，且冷启动不自动联网（${size.width.round()}px）', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var requests = 0;
      final lib = Library(
        sqlite3.openInMemory(),
        bangumiRequest: (_, _) async {
          requests++;
          return {};
        },
      );
      addTearDown(lib.dispose);
      final s = Source.parse(
        jsonEncode({
          'id': 'home-ui',
          'name': '测试源',
          'version': 1,
          'items': [
            {
              'id': 'ep1',
              'title': 'FX战士久留美',
              'series': 'fx',
              'episode': 3,
              'cut': 'tv',
              'kind': 'regular',
              'url': 'https://example.org/fx/3.mp4',
            },
          ],
        }),
      );
      lib.install(s);
      lib.record(
        Watch(
          s.items.single.item,
          s.items.single,
          const Duration(minutes: 10),
          const Duration(minutes: 24),
          false,
        ),
      );
      await tester.pumpWidget(StarVeil(lib));
      await tester.pumpAndSettle();
      expect(requests, 0);
      expect(find.text('新番时间表'), findsOneWidget);
      expect(find.text('动画排行榜'), findsOneWidget);
      expect(find.text('Bangumi 搜番'), findsOneWidget);
      expect(find.text('继续观看'), findsOneWidget);
      expect(find.text('10:00 / 24:00'), findsOneWidget);
      expect(find.text('剩余 14 分钟'), findsOneWidget);
      expect(find.text('我的番剧'), findsOneWidget);
      expect(find.text('第 3 集'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('侧边栏始终保持 Kazumi 选中态标签与一致图标，占位卡片支持多风格实时切换', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();

    final railHome = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(railHome.labelType, NavigationRailLabelType.selected);
    expect(find.byIcon(Icons.trending_up_rounded), findsNothing);
    expect(find.byIcon(Icons.favorite_outline_rounded), findsNothing);

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    final railMine = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(railMine.labelType, NavigationRailLabelType.selected);

    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();
    expect(find.text('封面占位与加载卡片'), findsOneWidget);
    for (final style in PosterPlaceholderStyle.values) {
      expect(find.text(style.label), findsOneWidget);
    }
    await tester.ensureVisible(find.text('极光柔光'));
    await tester.tap(find.text('极光柔光'));
    await tester.pumpAndSettle();
    expect(lib.placeholderStyle, PosterPlaceholderStyle.aurora);

    await tester.ensureVisible(find.text('标题字标'));
    await tester.tap(find.text('标题字标'));
    await tester.pumpAndSettle();
    expect(lib.placeholderStyle, PosterPlaceholderStyle.monogram);

    await tester.ensureVisible(find.text('纯色留白'));
    await tester.tap(find.text('纯色留白'));
    await tester.pumpAndSettle();
    expect(lib.placeholderStyle, PosterPlaceholderStyle.minimal);

    await tester.ensureVisible(find.text('经典海景'));
    await tester.tap(find.text('经典海景'));
    await tester.pumpAndSettle();
    expect(lib.placeholderStyle, PosterPlaceholderStyle.coast);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Windows 默认对齐 Kazumi 极简窗口按钮，可在外观设置中开启三键', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回上个页面'), findsNothing);
    expect(find.byTooltip('最小化'), findsNothing);
    expect(find.byTooltip('最大化'), findsNothing);
    expect(find.byTooltip('关闭窗口'), findsOneWidget);

    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('显示最小化与最大化按钮'));
    await tester.tap(find.text('显示最小化与最大化按钮'));
    await tester.pumpAndSettle();
    expect(lib.showWindowControls, isTrue);
    expect(find.byTooltip('最小化'), findsOneWidget);
    expect(find.byTooltip('最大化'), findsOneWidget);
    expect(find.byTooltip('关闭窗口'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

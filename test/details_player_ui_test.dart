import 'dart:convert';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/bangumi.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/discovery.dart';
import 'package:starveil/external_player.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';
import 'package:starveil/placeholder_card.dart';
import 'package:starveil/playback_options.dart';
import 'package:starveil/settings.dart';
import 'package:starveil/theme.dart';
import 'package:starveil/window_frame.dart';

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
      expect(find.text('我的片库 (1)'), findsOneWidget);
      expect(find.text('今日放送'), findsOneWidget);
      expect(find.text('热门排行'), findsOneWidget);
      expect(find.text('1 源'), findsOneWidget);
      expect(find.text('继续观看'), findsOneWidget);
      expect(find.text('10:00 / 24:00'), findsOneWidget);
      expect(find.text('剩余 14 分钟'), findsOneWidget);
      expect(find.text('第 3 集'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('首页支持直达搜索、多部续播切换，且无痕模式不请求在线榜单', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var bangumiCalls = 0;
    final lib = Library(
      sqlite3.openInMemory(),
      bangumiRequest: (_, _) async {
        bangumiCalls++;
        return {'data': []};
      },
    );
    addTearDown(lib.dispose);
    final s = Source.parse(
      jsonEncode({
        'id': 'mix',
        'name': '综合源',
        'version': 1,
        'items': [
          {
            'id': 'sun-1',
            'series': 'sun',
            'title': '今天是太阳雨',
            'episode': 12,
            'season': 1,
            'cut': 'tv',
            'kind': 'regular',
            'url': 'https://example.org/sun/12.mp4',
          },
          {
            'id': 'fr-1',
            'series': 'frieren',
            'title': '葬送的芙莉莲',
            'episode': 18,
            'season': 1,
            'cut': 'tv',
            'kind': 'regular',
            'url': 'https://example.org/fr/18.mp4',
          },
        ],
      }),
    );
    lib.install(s);
    lib.record(
      Watch(
        s.items[0].item,
        s.items[0],
        const Duration(minutes: 28),
        const Duration(minutes: 45),
        false,
      ),
    );
    lib.record(
      Watch(
        s.items[1].item,
        s.items[1],
        const Duration(minutes: 14),
        const Duration(minutes: 24),
        false,
      ),
    );

    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    expect(find.text('14:00 / 24:00'), findsOneWidget);
    await tester.tap(find.textContaining('今天是太阳雨 ·'));
    await tester.pumpAndSettle();
    expect(find.text('28:00 / 45:00'), findsOneWidget);

    lib.privacy(true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('今日放送'));
    await tester.pumpAndSettle();
    expect(bangumiCalls, 0);
    expect(find.text('无痕观看期间不加载在线放送表与排行榜。'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '太阳雨');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('仅搜索本机记录'), findsOneWidget);
    expect(find.text('今天是太阳雨'), findsWidgets);
  });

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

  testWidgets('发现页支持标签筛选、排序与翻页加载更多', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final requested = <String>[];
    final lib = Library(
      sqlite3.openInMemory(),
      bangumiRequest: (uri, body) async {
        requested.add('${uri.path}?${uri.query}|${body?['sort']}|${body?['filter']}');
        final offset = int.tryParse(uri.queryParameters['offset'] ?? '0') ?? 0;
        final isTag = body != null && '${body['filter']}'.contains('奇幻');
        if (isTag) {
          return {
            'data': [
              {
                'id': 9001,
                'type': 2,
                'name': 'Fantasy One',
                'name_cn': '奇幻测试番',
                'rating': {'rank': 12, 'score': 8.9},
              },
            ],
          };
        }
        return {
          'data': [
            for (var i = 0; i < 20; i++)
              {
                'id': offset + i + 1,
                'type': 2,
                'name': 'Anime ${offset + i + 1}',
                'name_cn': '排行番剧 ${offset + i + 1}',
                'rating': {'rank': offset + i + 1, 'score': 8.2},
              },
          ],
        };
      },
    );
    addTearDown(lib.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(dark: true),
        home: DiscoveryPage(lib, BrowseTab.ranking, (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('排行番剧 1'), findsOneWidget);
    final list = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('排行番剧 21'),
      300,
      scrollable: list,
    );
    await tester.pumpAndSettle();
    expect(requested.any((r) => r.contains('offset=20')), isTrue);
    expect(find.text('排行番剧 21'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('奇幻'),
      -400,
      scrollable: list,
    );
    await tester.tap(find.text('奇幻'));
    await tester.pumpAndSettle();
    expect(find.text('奇幻测试番'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('详情页按需懒加载吐槽、角色、关联与制作人员，点击关联动画可进入详情', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final paths = <String>[];
    final subject = Subject.parse({
      'id': 400123,
      'type': 2,
      'name': 'FX Senshi Kurumi-chan',
      'name_cn': 'FX战士久留美',
      'date': '2026-10-01',
      'summary': '简介文本',
      'rating': {'rank': 3893, 'score': 6.7},
    })!;
    final lib = Library(
      sqlite3.openInMemory(),
      bangumiRequest: (uri, _) async {
        paths.add(uri.path);
        if (uri.path == '/v0/subjects/400123') return subject.json;
        if (uri.path == '/p1/subjects/400123/comments') {
          return {
            'data': [
              {
                'comment': '第一集太刺激了',
                'rate': 8,
                'updatedAt': 1760000000,
                'user': {'nickname': '观影观众A'},
              },
            ],
          };
        }
        if (uri.path == '/v0/subjects/400123/characters') {
          return [
            {
              'id': 11,
              'name': '福贺久留美',
              'relation': '主角',
              'actors': [
                {'id': 21, 'name': '声优甲'},
              ],
            },
          ];
        }
        if (uri.path == '/v0/subjects/400123/subjects') {
          return [
            {
              'id': 400999,
              'type': 2,
              'name': 'FX Season 2',
              'name_cn': 'FX战士 第二季',
              'relation': '续集',
            },
          ];
        }
        if (uri.path == '/v0/subjects/400999') {
          return {
            'id': 400999,
            'type': 2,
            'name': 'FX Season 2',
            'name_cn': 'FX战士 第二季',
            'summary': '续集简介',
          };
        }
        if (uri.path == '/v0/subjects/400123/persons') {
          return [
            {'id': 31, 'name': 'Passione', 'relation': '动画制作'},
          ];
        }
        return {};
      },
    );
    addTearDown(lib.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(dark: true),
        home: Details(lib, subject.reference, online: subject),
      ),
    );
    await tester.pumpAndSettle();
    expect(paths, ['/v0/subjects/400123']);

    await tester.tap(find.text('吐槽'));
    await tester.pumpAndSettle();
    expect(find.text('第一集太刺激了'), findsOneWidget);
    expect(find.text('观影观众A'), findsOneWidget);

    await tester.tap(find.text('角色'));
    await tester.pumpAndSettle();
    expect(find.text('福贺久留美'), findsOneWidget);
    expect(find.text('CV: 声优甲'), findsOneWidget);

    await tester.tap(find.text('制作人员'));
    await tester.pumpAndSettle();
    expect(find.text('Passione'), findsOneWidget);
    expect(find.text('动画制作'), findsOneWidget);

    await tester.tap(find.text('关联'));
    await tester.pumpAndSettle();
    expect(find.text('FX战士 第二季'), findsOneWidget);
    await tester.tap(find.text('FX战士 第二季'));
    await tester.pumpAndSettle();
    expect(find.text('续集简介'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('片库支持五态追番分类筛选与评分片名排序', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final a = Subject.parse({
      'id': 101,
      'type': 2,
      'name_cn': '星辰序曲',
      'rating': {'score': 7.5},
    })!;
    final b = Subject.parse({
      'id': 102,
      'type': 2,
      'name_cn': '碧海长歌',
      'rating': {'score': 9.2},
    })!;
    lib.setWatchStatus(a.reference, WatchStatus.watching);
    lib.setWatchStatus(b.reference, WatchStatus.watched);
    expect(lib.statusOf(a.work), WatchStatus.watching);
    expect(lib.statusOf(b.work), WatchStatus.watched);

    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    await tester.tap(find.text('片库'));
    await tester.pumpAndSettle();
    expect(find.text('星辰序曲'), findsOneWidget);
    expect(find.text('碧海长歌'), findsOneWidget);

    await tester.tap(find.text('看过 (1)'));
    await tester.pumpAndSettle();
    expect(find.text('碧海长歌'), findsOneWidget);
    expect(find.text('星辰序曲'), findsNothing);

    await tester.tap(find.text('全部 (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('评分'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('碧海长歌')).dx,
      lessThan(tester.getTopLeft(find.text('星辰序曲')).dx),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('片库历史记录支持单条删除与清空确认，且不影响收藏', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final s = Source.parse(
      jsonEncode({
        'id': 'hist',
        'name': '综合源',
        'version': 1,
        'items': [
          {
            'id': 'ep-1',
            'series': 'show1',
            'title': '今天是太阳雨',
            'episode': 1,
            'season': 1,
            'cut': 'tv',
            'kind': 'regular',
            'url': 'https://example.org/show1/1.mp4',
          },
          {
            'id': 'ep-2',
            'series': 'show2',
            'title': '葬送的芙莉莲',
            'episode': 2,
            'season': 1,
            'cut': 'tv',
            'kind': 'regular',
            'url': 'https://example.org/show2/2.mp4',
          },
        ],
      }),
    );
    lib.install(s);
    lib.favorite(s.items[0]);
    lib.record(
      Watch(
        s.items[0].item,
        s.items[0],
        const Duration(minutes: 12),
        const Duration(minutes: 45),
        false,
      ),
    );
    lib.record(
      Watch(
        s.items[1].item,
        s.items[1],
        const Duration(minutes: 10),
        const Duration(minutes: 24),
        false,
      ),
    );

    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    await tester.tap(find.text('片库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('历史').last);
    await tester.pumpAndSettle();
    expect(find.text('今天是太阳雨'), findsOneWidget);
    expect(find.text('葬送的芙莉莲'), findsOneWidget);

    await tester.tap(find.byTooltip('删除这条记录').first);
    await tester.pumpAndSettle();
    expect(lib.history.length, 1);

    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(find.text('清空观看历史？'), findsOneWidget);
    await tester.tap(find.text('清空').last);
    await tester.pumpAndSettle();
    expect(lib.history, isEmpty);
    expect(find.text('暂无观看记录'), findsOneWidget);
    expect(lib.favorites.containsKey(s.items[0].work), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('外观设置支持 OLED 纯黑模式与多套主题配色实时生效，外部播放器地址校验安全', (tester) async {
    expect(isSafeExternalTarget('https://example.org/video.mp4'), isTrue);
    expect(isSafeExternalTarget('https://user:pass@example.org/a.mp4'), isFalse);
    expect(isSafeExternalTarget(''), isFalse);

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('OLED 纯黑模式'));
    await tester.pumpAndSettle();
    expect(lib.oledDark, isTrue);
    expect(
      Theme.of(tester.element(find.text('OLED 纯黑模式'))).colorScheme.surface,
      Colors.black,
    );

    await tester.tap(find.text('深海靛蓝'));
    await tester.pumpAndSettle();
    expect(lib.themeAccent, ThemeAccent.ocean);
    expect(tester.takeException(), isNull);
  });

  test('播放器倍速步进、格式化与上下集邻接查询正确工作', () {
    expect(playbackRates, [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]);
    expect(stepPlaybackRate(1.0, 1), 1.25);
    expect(stepPlaybackRate(1.0, -1), 0.75);
    expect(stepPlaybackRate(0.5, -1), 0.5);
    expect(stepPlaybackRate(3.0, 1), 3.0);
    expect(formatPlaybackRate(1.0), '1.0×');
    expect(formatPlaybackRate(1.25), '1.25×');
    expect(formatPlaybackRate(2.5), '2.5×');

    final source = Source.parse(
      jsonEncode({
        'id': 'adj-test',
        'name': '测试源',
        'version': 1,
        'items': [
          {
            'id': 'ep1',
            'title': '星辰',
            'series': 's1',
            'episode': 1,
            'season': 1,
            'cut': 'tv',
            'kind': 'regular',
            'url': 'https://example.org/1.mp4',
          },
          {
            'id': 'ep2',
            'title': '星辰',
            'series': 's1',
            'episode': 2,
            'season': 1,
            'cut': 'tv',
            'kind': 'regular',
            'url': 'https://example.org/2.mp4',
          },
          {
            'id': 'ep3',
            'title': '星辰',
            'series': 's1',
            'episode': 3,
            'season': 1,
            'cut': 'tv',
            'kind': 'regular',
            'url': 'https://example.org/3.mp4',
          },
        ],
      }),
    );
    final eps = [for (final item in source.items) Episode(item, [item])];
    expect(adjacent(eps[1], eps)?.id, eps[2].id);
    expect(adjacent(eps[1], eps, offset: -1)?.id, eps[0].id);
    expect(adjacent(eps[0], eps, offset: -1), isNull);
    expect(adjacent(eps[2], eps), isNull);
  });

  testWidgets('播放控制设置页展示新增快捷键且 Windows 置顶通道正确传参', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    const window = MethodChannel('app.starveil/window');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(window, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(window, null);
      debugDefaultTargetPlatformOverride = null;
    });
    await setWindowAlwaysOnTop(true);
    await setWindowAlwaysOnTop(false);
    expect(
      calls
          .where((c) => c.method == 'setAlwaysOnTop')
          .map((c) => c.arguments)
          .toList(),
      [true, false],
    );

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(dark: true),
        home: SettingsPage(
          lib,
          initial: SettingsSection.controls,
          onImport: (_) {},
          onDownloads: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('静音 / 取消静音'), findsOneWidget);
    expect(find.text('减慢 / 加快倍速'), findsOneWidget);
    expect(find.text('上一集 / 下一集'), findsOneWidget);
    expect(find.text('锁定 / 解锁屏幕'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

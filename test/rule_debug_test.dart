import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';
import 'package:starveil/rule_debug.dart';
import 'package:starveil/subscriptions.dart';

import 'rules_test.dart' show fixture, results, details, apiSearch, apiDetail;
import 'starveil_test.dart' show source;

const html = {
  RuleStep.search: results,
  RuleStep.chapters: details,
  RuleStep.resolve: '<video><source src="/media.m3u8?key=hidden"></video>',
};

void main() {
  late Library lib;
  setUp(() => lib = Library(sqlite3.openInMemory()));
  tearDown(() => lib.dispose());

  for (final mode in ['css', 'xpath']) {
    test('$mode 离线运行与单步切换，结果不携带作品、域名、链接或样本内容', () async {
      final d = RuleDebugger.offline(fixture(mode));
      addTearDown(d.dispose);
      await d.run(RuleStep.search, throughResolve: true, samples: html);
      expect(d.workCount, 2);
      expect(d.results[RuleStep.search]!.matches['searchList'], 2);
      expect(d.results[RuleStep.chapters]!.matches['chapterResult'], 5);
      expect(
        d.results[RuleStep.chapters]!.message,
        contains('正片 2 集 · 特别篇 1 集 · 待核对 1 条'),
      );
      expect(d.results[RuleStep.resolve]!.message, contains('直链'));
      d.selectLine(2);
      expect(d.results.keys, [RuleStep.search, RuleStep.chapters]);
      await d.run(RuleStep.resolve, samples: html);
      expect(d.results[RuleStep.resolve]!.matches['playSelector'], 1);
      expect(d.mediaHost, isNull);
      expect(d.ready(RuleStep.media), isFalse);
      final text = d.results.values
          .map((r) => '${r.message} ${r.matches}')
          .join();
      for (final private in [
        '潮汐列车',
        'hidden',
        'https:',
        '/media',
        'example.org',
        '预告',
      ]) {
        expect(text, isNot(contains(private)));
      }
      d.selectWork(1);
      expect(d.lineCount, 0);
      expect(d.results.keys, [RuleStep.search]);
      await d.run(RuleStep.chapters);
      expect(d.results[RuleStep.chapters]!.state, CheckState.failed);
      expect(d.ready(RuleStep.resolve), isFalse);
      await d.run(RuleStep.chapters, samples: html);
      expect(d.lineCount, 5);
    });
  }

  test('临时 API 选择器使用原解析器，改动失效范围仅限本步骤及下游', () async {
    final s = fixture('api');
    final original = jsonEncode(s.data);
    final d = RuleDebugger.offline(s);
    addTearDown(d.dispose);
    const samples = {RuleStep.search: apiSearch, RuleStep.chapters: apiDetail};
    await d.run(RuleStep.search, throughResolve: true, samples: samples);
    expect(d.results[RuleStep.chapters]!.matches['episodesPath'], 2);
    d.trySelectors(RuleStep.chapters, {'episodeNamePath': r'$.missing'});
    expect(d.results.keys, [RuleStep.search]);
    await d.run(RuleStep.chapters, samples: samples);
    final failed = d.results[RuleStep.chapters]!;
    expect(failed.state, CheckState.failed);
    expect(failed.matches['episodeNamePath'], 0);
    expect(
      () => d.trySelectors(RuleStep.chapters, {'episodeNamePath': r'$..name'}),
      throwsFormatException,
    );
    expect(
      () => d.trySelectors(RuleStep.search, {
        'baseURL': 'https://other.example/',
      }),
      throwsFormatException,
    );
    expect(d.selectors(RuleStep.chapters)['episodeNamePath'], r'$.missing');
    d.restoreSelectors();
    expect(d.results, isEmpty);
    expect(d.modified, isFalse);
    await d.run(RuleStep.search, throughResolve: true, samples: samples);
    expect(d.results[RuleStep.resolve]!.state, CheckState.passed);
    expect(jsonEncode(s.data), original);
  });

  test('原生 JSON 搜索响应按作品分组，超限和错误样本不残留旧结果', () async {
    final s = Source.parse(
      jsonEncode({
        'version': 1,
        'id': 'demo',
        'name': '目录',
        'search': 'https://example.org/find?q={query}',
      }),
    );
    final d = RuleDebugger.offline(s);
    addTearDown(d.dispose);
    await d.run(
      RuleStep.search,
      throughResolve: true,
      samples: {
        RuleStep.search: jsonEncode([
          ...source('a').data['items'],
          {...source('b').data['items'][0], 'id': 'other', 'bangumi': 55},
        ]),
      },
    );
    expect(d.workCount, 2);
    expect(d.lineCount, 3);
    d.selectWork(1);
    await d.run(RuleStep.chapters, throughResolve: true);
    expect(d.lineCount, 1);
    await d.run(RuleStep.search, samples: {RuleStep.search: '字' * 700000});
    expect(d.results.values.single.message, contains('2 MB'));
    expect(d.workCount, 0);
    expect(d.lineCount, 0);
    await d.run(
      RuleStep.search,
      samples: {RuleStep.search: '{"secret" invalid'},
    );
    expect(d.results.values.single.state, CheckState.failed);
    expect(d.results.values.single.message, isNot(contains('secret')));
  });

  test('显式检测只读取选定来源，媒体 HEAD 独立触发，结果不进入片库', () async {
    final s = fixture('css');
    lib.install(s);
    final calls = <Uri>[];
    var status = 405;
    final d = lib.checkSource(
      s,
      read: (request) async {
        final uri = request.uri;
        calls.add(uri);
        if (uri.path == '/search') return results;
        if (uri.path == '/a') return details;
        if (uri.path == '/sp') return html[RuleStep.resolve]!;
        fail('非预期请求');
      },
      head: (uri) async {
        calls.add(uri);
        return status;
      },
    );
    addTearDown(d.dispose);
    expect(calls, isEmpty);
    await d.run(RuleStep.search, keyword: '个人关键词', throughResolve: true);
    expect(calls.map((u) => u.path), ['/search', '/a']);
    final health = lib.health[s.id]!;
    expect(health.passed, 1);
    expect(health.media, isNull);
    expect(d.selectors(RuleStep.search), isEmpty);
    d.selectLine(2);
    await d.run(RuleStep.resolve);
    expect(calls.last.path, '/sp');
    expect(d.mediaHost, 'media.example.org');
    await d.run(RuleStep.media);
    expect(calls.last.path, '/media.m3u8');
    expect(health.media!.state, CheckState.unknown);
    status = 302;
    await d.run(RuleStep.media);
    expect(health.media!.state, CheckState.unknown);
    status = 200;
    await d.run(RuleStep.media);
    expect(health.media!.state, CheckState.passed);
    expect(health.passed, 2);
    expect(health.lastPassed, isNotNull);
    expect(health.summary, isNot(contains('hidden')));
    expect(health.summary, isNot(contains('个人关键词')));
    expect(lib.remote, isEmpty);
    expect(lib.checks, isEmpty);
    expect(lib.history, isEmpty);
    expect(
      lib.db.select("SELECT category FROM library WHERE category!='source'"),
      isEmpty,
    );
  });

  test('无匹配不算故障，字段缺失、超时与网络错误分类且不回显异常原文', () async {
    final s = fixture('xpath');
    lib.install(s);
    Object value = '<main/>';
    final d = lib.checkSource(
      s,
      read: (_) async {
        final result = value;
        if (result is String) return result;
        throw result;
      },
    );
    addTearDown(d.dispose);
    Future<void> run() =>
        d.run(RuleStep.search, keyword: 'sample', throughResolve: true);
    await run();
    final health = lib.health[s.id]!;
    expect(health.empty, 1);
    expect(health.failed, 0);
    value = '<article class="work"><h3><a>测试</a></h3></article>';
    await run();
    expect(health.last!.matches['searchResult'], 0);
    expect(health.failed, 1);
    value = TimeoutException('secret');
    await run();
    expect(health.summary, contains('超时'));
    value = const HttpException('HTTP 503');
    await run();
    expect(health.summary, contains('503'));
    for (final failure in [
      const HttpException('HTTP 401 https://example.org/?key=secret'),
      const FormatException('secret'),
      const SocketException('secret'),
    ]) {
      value = failure;
      await run();
      expect(health.summary, isNot(contains('secret')));
      expect(d.results.length, 1);
    }
    expect(health.failed, 6);
    expect(health.lastPassed, isNull);
  });

  test('停止、停用再启用或替换来源时不继续请求，不记录迟到结果', () async {
    for (final action in ['stop', 'disable', 'replace', 'dispose']) {
      final s = fixture('css');
      lib.install(s);
      final pending = Completer<String>();
      var calls = 0;
      final d = lib.checkSource(
        s,
        read: (_) async {
          calls++;
          return pending.future;
        },
      );
      final request = d.run(
        RuleStep.search,
        keyword: 'sample',
        throughResolve: true,
      );
      switch (action) {
        case 'stop':
          d.reset();
        case 'disable':
          lib.enable(s.id, false);
          lib.enable(s.id, true);
        case 'replace':
          lib.install(fixture('css'));
        case 'dispose':
          d.dispose();
      }
      pending.complete(results);
      await request;
      expect(calls, 1);
      expect(d.results, isEmpty);
      expect(lib.health, isEmpty);
      if (action != 'dispose') d.dispose();
    }
  });

  test('静态目录前三步不联网，无痕不计入统计，更新和回退清除旧检测', () async {
    final s = source('a');
    lib.install(s);
    Future<void> check() async {
      final d = lib.checkSource(
        s,
        read: (_) => fail('静态目录无需请求'),
        head: (_) => fail('不能自动请求媒体'),
      );
      addTearDown(d.dispose);
      await d.run(RuleStep.search, throughResolve: true);
      expect(d.results, hasLength(3));
      expect(d.ready(RuleStep.media), isTrue);
    }

    lib.privacy(true);
    await check();
    expect(lib.health, isEmpty);
    lib.privacy(false);
    await check();
    expect(lib.health[s.id]!.passed, 1);
    lib.install(source('a', nums: [2]));
    expect(lib.health, isEmpty);
    lib.rollback(s.id);
    expect(lib.health, isEmpty);
  });

  for (final width in [360.0, 1280.0]) {
    for (final page in [false, true]) {
      testWidgets('从编辑器载入${page ? '播放页' : '播放接口'}示例，预览和调试不安装 $width', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 820);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(StarVeil(lib));
        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await tap(find.text('我的'));
        await tap(find.text('规则设置'));
        await tap(find.text('新建或粘贴规则'));
        await tap(find.text(page ? '播放页示例' : '播放接口示例'));
        expect(find.text('播放接口示例'), findsNothing);
        await tap(find.text('校验并预览'));
        expect(
          find.textContaining(page ? 'POST · 表单' : 'POST · JSON'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining(
              page ? '同源 JSON 接口' : 'player.example.org',
            ),
          ),
          findsOneWidget,
        );
        await tap(find.text('离线调试'));
        await tap(find.text('载入示例'));
        await tap(find.text('运行三步'));
        await tester.scrollUntilVisible(
          find.text(page ? '播放页与同源接口已解析 · HTTPS' : '播放接口已解析 · HTTPS'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('urlPath × 1'), findsOneWidget);
        if (page) expect(find.text('playSelector × 1'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tap(find.text('取消'));
        expect(lib.sources, isEmpty);
        expect(lib.health, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('规则调试使用样本并能临时修改字段，宽度 $width', (tester) async {
      tester.view.physicalSize = Size(width, 880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final s = fixture('css');
      lib.install(s);
      await tester.pumpWidget(StarVeil(lib));
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('来源与设置'));
      await tap(find.text('规则管理'));
      await tap(find.text('规则调试'));
      await tap(find.text('载入示例'));
      await tap(find.text('运行三步'));
      expect(find.text('searchList × 1'), findsOneWidget);
      await tap(find.byTooltip('试调搜索选择器'));
      await tester.enterText(find.byType(TextFormField).first, '.missing');
      await tap(find.text('临时应用'));
      expect(find.text('searchList × 1'), findsNothing);
      await tap(find.text('执行搜索'));
      expect(find.text('searchList × 0'), findsOneWidget);
      await tap(find.text('恢复原选择器'));
      await tap(find.text('运行三步'));
      await tester.scrollUntilVisible(
        find.text('静态播放页已解析 · HTTPS'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('playSelector × 1'), findsOneWidget);
      expect(s.data['searchList'], 'article.work');
      expect(lib.health, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  test('混合规则沿用域名限制，越界地址和空播放页均停在失败步骤', () async {
    final api = fixture('api').data;
    api['searchApiConfig']['sourceTemplate'] =
        'https://media.example.org/series/@source';
    final mixed = Source.parse(
      jsonEncode({
        ...fixture('xpath').data,
        'searchMode': 'api',
        'searchApiConfig': api['searchApiConfig'],
      }),
    );
    lib.install(mixed);
    final calls = <String>[];
    final check = lib.checkSource(
      mixed,
      read: (request) async {
        final uri = request.uri;
        calls.add(uri.path);
        if (uri.path == '/api/search') return apiSearch;
        if (uri.path == '/series/train') {
          return '<ul class="episodes"><li><a href="https://other.example/play?key=private">01</a></li><li><a href="/page">02</a></li></ul>';
        }
        if (uri.path == '/page') return '<html></html>';
        fail('不应请求其他地址');
      },
    );
    addTearDown(check.dispose);
    await check.run(RuleStep.search, keyword: '样本', throughResolve: true);
    expect(calls, ['/api/search', '/series/train']);
    expect(check.results[RuleStep.resolve]!.message, contains('域名'));
    expect(check.ready(RuleStep.media), isFalse);
    check.selectLine(1);
    await check.run(RuleStep.resolve);
    expect(check.results[RuleStep.resolve]!.matches['playSelector'], 0);
    expect(lib.health[mixed.id]!.failed, 2);
    expect(check.mediaHost, isNull);
  });

  testWidgets('静态目录检测独立于媒体请求，停用后保留离线调试入口', (tester) async {
    final s = source('a');
    lib.install(s);
    await tester.pumpWidget(StarVeil(lib));
    await tester.tap(find.byTooltip('来源与设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('规则管理'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('健康检测'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('健康检测'));
    await tester.pumpAndSettle();
    expect(lib.health, isEmpty);
    await tester.tap(find.text('检测前三步'));
    await tester.pumpAndSettle();
    expect(lib.health[s.id]!.passed, 1);
    expect(lib.health[s.id]!.media, isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining('规则通过'), findsOneWidget);
    lib.enable(s.id, false);
    await tester.pumpAndSettle();
    final button = find.widgetWithText(TextButton, '健康检测');
    expect(tester.widget<TextButton>(button).onPressed, isNull);
    expect(find.text('规则调试'), findsOneWidget);
  });

  testWidgets('旧版不兼容规则不会阻止启动，保留原文直到确认修正', (tester) async {
    final valid = fixture('play-api');
    final old = fixture('play-api').data;
    old['searchApiConfig']['request']['bodyType'] = 'unknown';
    final db = sqlite3.openInMemory();
    db.execute(
      'CREATE TABLE library (category TEXT, id TEXT, data TEXT NOT NULL, PRIMARY KEY(category,id))',
    );
    db.execute('INSERT INTO library VALUES (?, ?, ?)', [
      'source',
      valid.id,
      jsonEncode(old),
    ]);
    final restored = Library(db);
    addTearDown(restored.dispose);
    expect(restored.searchable, isEmpty);
    expect(restored.incompatibleSources[valid.id], old);
    await tester.pumpWidget(StarVeil(restored));
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('我的'));
    await tap(find.text('规则设置'));
    await tap(find.textContaining('规则需修正'));
    expect(find.text('修正规则'), findsOneWidget);
    expect(
      jsonDecode(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
      ),
      old,
    );
    await tester.enterText(find.byType(TextField), jsonEncode(valid.data));
    await tap(find.text('校验并预览'));
    expect(restored.searchable, isEmpty);
    await tap(find.text('确认替换'));
    expect(restored.incompatibleSources, isEmpty);
    expect(restored.searchable.single.id, valid.id);
    expect(
      jsonDecode(
        db
            .select("SELECT data FROM library WHERE category='source'")
            .single['data'],
      ),
      valid.data,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('未安装的导入预览只开放离线调试，退出不安装', (tester) async {
    await tester.pumpWidget(StarVeil(lib));
    final context = tester.element(find.byType(Home));
    final pending = previewSource(context, lib, fixture('api'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('离线调试'));
    await tester.pumpAndSettle();
    expect(find.text('载入示例'), findsOneWidget);
    expect(find.text('健康检测'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await pending;
    expect(lib.sources, isEmpty);
  });
}

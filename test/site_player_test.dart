import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart' show Details;
import 'package:starveil/site_browser.dart';
import 'package:starveil/site_player.dart';

import 'rules_test.dart' show fixture, results, details;

const channel = MethodChannel('app.starveil/site_player');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late Source source;
  late Library lib;
  late Future<String?> Function() video;
  late Future<void> Function() open;
  setUp(() {
    source = fixture('xpath');
    lib = Library(sqlite3.openInMemory())..install(source);
    calls.clear();
    open = () async {};
    video = () async => jsonEncode('https://media.example.org/sample.mp4');
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'open') await open();
      if (call.method == 'video') return video();
      if (call.method == 'back') return false;
      if (call.method == 'reload') return true;
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    lib.dispose();
  });

  testWidgets('网页优先的分集可选第二条线路，确认前不加载网页，仍可选择原生播放', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    source = Source.parse(
      jsonEncode({...source.data, 'preferSitePlayer': true}),
    );
    lib.install(source);
    final entry = (await source.lookup('样本', read: (_) async => results)).last;
    final lines = await source.expand(
      entry,
      read: (_) async =>
          details.replaceAll('.mp4', '.html').replaceAll('.m3u8', '.html'),
    );
    lib.cacheResults(lines);
    final episode = lib.episodes(entry).first;
    expect(preferSite(lib, episode), isTrue);
    expect(
      preferSite(
        lib,
        Episode(episode.info, [
          ...episode.lines,
          Binding({...episode.info.data, 'offline': true}),
        ]),
      ),
      isFalse,
    );
    await tester.pumpWidget(MaterialApp(home: Details(lib, entry)));
    await tester.pumpAndSettle();
    expect(find.byTooltip('原生播放'), findsWidgets);
    final tile = find.text(episode.info.label).first;
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('线路 2'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('站内播放'));
    await tester.pumpAndSettle();
    expect(calls.single.arguments['url'], endsWith('/1-b.html'));
    await tester.tap(find.byTooltip('网页换线'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'close');
    await tester.tap(find.textContaining('线路 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('站内播放'));
    await tester.pumpAndSettle();
    expect(calls.last.arguments['url'], endsWith('/1.html'));
    await tester.tap(find.byTooltip('关闭网页'));
    await tester.pumpAndSettle();
    expect(calls.last.method, 'close');
    expect(lib.history, isEmpty);
    expect(tester.takeException(), isNull);
  });

  test('网页优先字段只接受布尔值', () {
    expect(
      () =>
          Source.parse(jsonEncode({...source.data, 'preferSitePlayer': 'yes'})),
      throwsFormatException,
    );
  });

  test('来源、更换站点及同站不同规则分别使用独立网页环境', () {
    Source withData(Json extra) =>
        Source.parse(jsonEncode({...source.data, ...extra}));
    expect(siteProfile(source), siteProfile(withData({'version': 'changed'})));
    expect(siteProfile(source), isNot(siteProfile(withData({'name': 'new'}))));
    expect(
      siteProfile(source),
      isNot(siteProfile(withData({'baseURL': 'https://other.example.org'}))),
    );
    expect(siteProfile(source), matches(RegExp(r'^sv[0-9a-f]{64}$')));
  });

  test('原生播放器只接收当前站点单一无参数 HTTPS 媒体', () {
    final page = Uri.parse('https://media.example.org/show');
    expect(
      publicSiteMedia(page, 'https://media.example.org/file.m3u8'),
      isNotNull,
    );
    for (final raw in [
      null,
      '',
      'blob:1',
      '/file.mp4',
      'https://user@media.example.org/file.mp4',
      'http://media.example.org/file.mp4',
      'https://media.example.org:8443/file.mp4',
      'https://other.example.org/file.mp4',
      'https://media.example.org/file.mp4?x=1',
      'https://media.example.org/file.mp4#part',
      'https://media.example.org/watch',
      'https://media.example.org/playlist.ts',
      'https://media.example.org/${'a' * 4100}.mp4',
    ]) {
      expect(publicSiteMedia(page, raw), isNull);
    }
  });

  Future<void> tap(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text));
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  Future<void> start(
    WidgetTester tester, {
    bool playback = true,
    List<Uri?>? results,
  }) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final line = Binding({
      'source': source.id,
      'url': 'https://media.example.org/watch?private=1',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () async {
                    final uri = await showSourceSite(
                      c,
                      lib,
                      source,
                      line: playback ? line : null,
                    );
                    results?.add(uri);
                  },
                  child: const Text('原站'),
                ),
                TextButton(
                  onPressed: () => clearSiteData(c, lib, source),
                  child: const Text('清除'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tap(tester, '原站');
    expect(calls, isEmpty);
    expect(find.textContaining('private=1'), findsNothing);
    if (!lib.private) await tap(tester, playback ? '站内播放' : '站内打开');
  }

  testWidgets('站内播放经确认打开，刷新不创建新环境，手动切回时关闭网页', (tester) async {
    final answers = <Uri?>[];
    await start(tester, results: answers);
    expect(calls.single.method, 'open');
    expect(calls.single.arguments['playback'], true);
    expect(calls.single.arguments['profile'], siteProfile(source));
    expect(calls.single.arguments['height'], greaterThan(0));
    await tester.tap(find.byTooltip('刷新网页'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换到原生播放器'));
    await tester.pumpAndSettle();
    expect(answers.single, Uri.parse('https://media.example.org/sample.mp4'));
    expect(calls.where((c) => c.method != 'bounds').map((c) => c.method), [
      'open',
      'reload',
      'video',
      'close',
    ]);
    expect(lib.history, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('站内网页随窗口及工具栏缩放，底边和右边始终贴合，复用同一页面', (tester) async {
    await start(tester);
    for (final size in [
      const Size(1260, 675),
      const Size(720, 360),
      const Size(360, 720),
    ]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpAndSettle();
      final change = calls.last;
      expect(change.method, 'bounds');
      final args = change.arguments;
      final scale = View.of(tester.element(find.byType(SitePlayer)))
          .devicePixelRatio;
      expect(args['x'], 0);
      expect(args['y'], greaterThan(0));
      expect(args['width'], (size.width * scale).round());
      expect(args['height'] + args['y'], (size.height * scale).round());
    }
    expect(calls.where((c) => c.method == 'open'), hasLength(1));
    await tester.tap(find.byTooltip('关闭网页'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('站内登录不会提供视频读取，清理需二次确认且只清理当前来源', (tester) async {
    await start(tester, playback: false);
    expect(calls.single.arguments['url'], 'https://media.example.org/');
    expect(calls.single.arguments['playback'], false);
    expect(find.byTooltip('切换到原生播放器'), findsNothing);
    await tester.tap(find.byTooltip('网页后退'));
    await tester.pumpAndSettle();
    await tap(tester, '清除');
    await tap(tester, '取消');
    expect(calls.where((c) => c.method == 'clear'), isEmpty);
    await tap(tester, '清除');
    await tap(tester, '确认清除');
    expect(calls.last.method, 'clear');
    expect(calls.last.arguments, {'profile': siteProfile(source)});
    expect(lib.sources.values.single, source);
  });

  testWidgets('无痕时不创建持久网页环境', (tester) async {
    lib.privacy(true);
    await start(tester);
    expect(find.text('站内播放'), findsNothing);
    expect(find.text('打开浏览器'), findsOneWidget);
    await tap(tester, '取消');
    expect(calls, isEmpty);
  });

  testWidgets('跨站结果留在网页，切换无痕关闭并忽略迟到数据', (tester) async {
    final answers = <Uri?>[];
    video = () async => jsonEncode('https://other.example.org/sample.mp4');
    await start(tester, results: answers);
    await tester.tap(find.byTooltip('切换到原生播放器'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未找到唯一'), findsOneWidget);
    final pending = Completer<String?>();
    video = () => pending.future;
    await tester.tap(find.byTooltip('切换到原生播放器'));
    await tester.pump();
    lib.privacy(true);
    await tester.pumpAndSettle();
    pending.complete(jsonEncode('https://media.example.org/sample.mp4'));
    await tester.pumpAndSettle();
    expect(answers, [null]);
    expect(calls.where((c) => c.method == 'close'), hasLength(1));
  });

  testWidgets('停用时释放尚在创建的原生页面，不重复关闭', (tester) async {
    final pending = Completer<void>();
    open = () => pending.future;
    await start(tester);
    lib.enable(source.id, false);
    await tester.pumpAndSettle();
    pending.complete();
    await tester.pumpAndSettle();
    expect(calls.map((c) => c.method), ['open', 'close']);
    expect(find.text('原站'), findsOneWidget);
  });
}

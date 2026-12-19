import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/downloads.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';
import 'package:starveil/player.dart';
import 'package:starveil/posters.dart';
import 'package:starveil/site_player.dart';

import '../test/support/rule_http.dart';

// 只把测试规则解析出的固定地址映射到本机样片。
class _QuickLibrary extends Library {
  _QuickLibrary() : super(sqlite3.openInMemory());
  int requests = 0;
  String? parsed;

  @override
  Future<bool> refresh(
    Binding ref, {
    ReadRule read = readRule,
    void Function(RuleAccessException)? onAccess,
  }) => super.refresh(
    ref,
    read: (_) async {
      requests++;
      return '<ul class="episodes"><li><a href="/watch/1">01</a></li></ul>';
    },
  );

  @override
  Future<String> address(Binding b) async {
    final url = await sources[b.source]!.rule!.resolve(
      b,
      (_) async =>
          '<script>var player_aaaa={"encrypt":0,"url":"/sample.mp4"}</script>',
    );
    parsed = url;
    return File(const String.fromEnvironment('SAMPLE')).uri.toString();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  testWidgets('旧网页优先规则长按封面播放，自动加载分集并在内置播放器续播', (tester) async {
    final lib = _QuickLibrary();
    addTearDown(lib.dispose);
    final config =
        jsonDecode(await rootBundle.loadString('examples/xpath.json')) as Json;
    final source = Source.parse(
      jsonEncode({...config, 'preferSitePlayer': true}),
    );
    lib.install(source);
    final entry = (await source.lookup(
      '样本',
      read: (_) async =>
          '<article class="work"><h3><a href="/show">样本</a></h3></article>',
    )).single;
    lib.cacheResults([entry]);
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    Future<void> checkPlayer() async {
      for (var i = 0; i < 90 && find.byTooltip('暂停').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 180));
        if (find.text('重试').evaluate().isNotEmpty) break;
      }
      expect(lib.parsed, 'https://media.example.org/sample.mp4');
      expect(find.byType(PlayerPage), findsOneWidget);
      expect(find.byType(SitePlayer), findsNothing);
      expect(find.byTooltip('暂停'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1200));
      await tester.tap(find.byTooltip('暂停'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(lib.resume()!.line.url, 'https://media.example.org/watch/1');
      expect(lib.requests, 1);
    }

    final card = find.byType(PosterCard).first;
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: card, matching: find.byType(IconButton)),
      findsNothing,
    );
    await tester.longPress(card);
    await checkPlayer();
    final first = lib.resume()!.position;
    expect(first, greaterThan(Duration.zero));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final tile = find.text('第 1 季 · 第 1 集');
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await checkPlayer();
    expect(lib.resume()!.position, greaterThan(first));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 300));
  });
  testWidgets('实际解码、暂停、返回与本地续播', (tester) async {
    const sample = String.fromEnvironment('SAMPLE');
    expect(
      sample,
      isNotEmpty,
      reason: '请用 --dart-define=SAMPLE=绝对路径 指定至少 12 秒的样片',
    );
    final library = Library(sqlite3.openInMemory());
    final file = Binding.local(sample, '测试样片');
    file.data['comments'] = [
      [3000, '测试弹幕', 'scroll'],
      [3200, '固定', 'top'],
    ];
    library.record(
      Watch(
        file.item,
        file,
        const Duration(seconds: 3),
        const Duration(seconds: 12),
        false,
      ),
    );
    await tester.pumpWidget(StarVeil(library));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续观看'));
    for (int i = 0; i < 100 && find.byTooltip('暂停').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byTooltip('暂停'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.tap(find.byTooltip('暂停'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(library.resume()!.position.inMilliseconds, greaterThan(3300));
    final paused = library.resume()!.position;
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byTooltip('退出全屏'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byTooltip('开启弹幕'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byTooltip('全屏'), findsOneWidget);
    expect(library.resume()!.position, paused);
    await tester.tap(find.text('弹幕设置 · 2'));
    await tester.pumpAndSettle();
    expect(find.text('样式与过滤'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('继续观看'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    library.dispose();
  });

  testWidgets('样例规则通过表单检索、页面与接口解析，下载后停用来源仍能播放', (tester) async {
    final media = File(const String.fromEnvironment('SAMPLE'));
    final dir = await media.parent.createTemp('rule-playback-');
    addTearDown(() => dir.delete(recursive: true));
    final lib = Library(sqlite3.openInMemory(), downloadDir: dir);
    addTearDown(lib.dispose);
    final source = Source.parse(
      await rootBundle.loadString('examples/play-page.json'),
    );
    final requests = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final path = req.uri.path;
      requests.add('${req.method} $path');
      await req.drain<void>();
      final res = req.response;
      if (path == '/movie.mp4') {
        res.headers.contentType = ContentType.parse('video/mp4');
        res.contentLength = await media.length();
        await media.openRead().pipe(res);
        return;
      }
      res.write(switch (path) {
        '/search' =>
          '<article class="work"><h3><a href="/show">demo</a></h3></article>',
        '/show' =>
          '<ul class="episodes"><li><a href="/watch/1">01</a></li></ul>',
        '/watch/1' => '<div id="player" data-api="/api/play/1"></div>',
        '/api/play/1' => '{"data":{"stream":"/movie.mp4"}}',
        _ => fail('非预期请求'),
      });
      await res.close();
    });
    final episode = await HttpOverrides.runWithHttpOverrides(() async {
      lib.install(source);
      final hit = (await lib.searchSource(source, 'demo')).single;
      expect(await lib.refresh(hit), isTrue);
      final task = lib.downloads.add(lib.episodes(hit).single.info);
      for (var i = 0; i < 100 && lib.downloads.busy(task); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(task.status, TaskStatus.complete, reason: task.error);
      expect(task.received, await media.length());
      lib.enable(source.id, false);
      return lib.episodes(hit).single;
    }, LocalRuleHttp(server.port));
    expect(episode.lines.single.offline, isTrue);
    expect(requests, [
      'POST /search',
      'GET /show',
      'GET /watch/1',
      'GET /api/play/1',
      'GET /movie.mp4',
    ]);
    await tester.pumpWidget(MaterialApp(home: PlayerPage(lib, episode)));
    for (var i = 0; i < 75 && find.byTooltip('暂停').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byTooltip('暂停'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.tap(find.byTooltip('暂停'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(lib.resume()!.position, greaterThan(Duration.zero));
    expect(lib.resume()!.line.offline, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 400));
  });

  const hls = String.fromEnvironment('HLS');
  testWidgets('首条线路不可用时保留续播位置并切换到同版 HLS', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    final manifest = File(hls);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final files = <String, File>{'stream.m3u8': manifest};
    for (final name in await manifest.readAsLines()) {
      if (RegExp(r'^[a-zA-Z0-9_-]+\.ts$').hasMatch(name)) {
        files[name] = File.fromUri(manifest.uri.resolve(name));
      }
    }
    server.listen((req) async {
      final name = req.uri.pathSegments.last;
      final file = files[name];
      final res = req.response;
      if (file == null) {
        res.statusCode = 404;
        await res.close();
        return;
      }
      res.headers.contentType = ContentType.parse(
        name.endsWith('.ts') ? 'video/mp2t' : 'application/vnd.apple.mpegurl',
      );
      res.contentLength = await file.length();
      await file.openRead().pipe(res);
    });
    final base = 'http://127.0.0.1:${server.port}';
    final good = Binding({
      ...Binding.local(hls, 'HLS 测试').data,
      'source': 'mock',
      'url': '$base/stream.m3u8',
      'cut': 'standard',
    });
    final bad = Binding({
      ...good.data,
      'key': 'missing',
      'url': '$base/missing.mp4',
    });
    lib.record(
      Watch(
        good.item,
        bad,
        const Duration(seconds: 3),
        const Duration(seconds: 12),
        false,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: PlayerPage(lib, Episode(good, [bad, good]))),
    );
    for (
      int i = 0;
      i < 150 &&
          find.byTooltip('暂停').evaluate().isEmpty &&
          find.text('重试').evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byTooltip('暂停'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.tap(find.byTooltip('暂停'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(lib.resume()!.line.key, good.key);
    expect(lib.resume()!.position.inMilliseconds, greaterThan(3200));
    await tester.pumpWidget(const SizedBox.shrink());
    lib.dispose();
  }, skip: hls.isEmpty);
}

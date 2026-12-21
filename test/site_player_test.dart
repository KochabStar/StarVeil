import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart' show Details, startingEpisode;
import 'package:starveil/rule_draft.dart';
import 'package:starveil/site_browser.dart';
import 'package:starveil/site_player.dart';

import 'rules_test.dart' show fixture, results, details;

const channel = MethodChannel('app.starveil/site_player');

class _Episodes extends Library {
  _Episodes() : super(sqlite3.openInMemory());
  int requests = 0;
  @override
  Future<bool> refresh(
    Binding ref, {
    ReadRule read = readRule,
    void Function(RuleAccessException)? onAccess,
  }) => super.refresh(
    ref,
    read: (_) async {
      requests++;
      return requests == 1 ? '<p>empty</p>' : details;
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late Source source;
  late Library lib;
  late Future<Object?> Function() video;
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

  testWidgets('旧网页优先规则默认显示播放，只有点网页备用按钮才选网页线路', (tester) async {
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
    expect(startingEpisode(lib, entry, lib.episodes(entry))?.id, episode.id);
    await tester.pumpWidget(MaterialApp(home: Details(lib, entry)));
    await tester.pumpAndSettle();
    expect(find.textContaining('网页优先'), findsNothing);
    expect(find.text('播放 · ${episode.info.label}'), findsOneWidget);
    final tile = find.byTooltip('网页播放').first;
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

  Future<void> tap(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text));
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  testWidgets('详情自动加载，失败后可以重试，重建和本机模式不重复联网', (tester) async {
    final catalog = _Episodes()..install(source);
    addTearDown(catalog.dispose);
    final entry = (await source.lookup('样本', read: (_) async => results)).last;
    await tester.pumpWidget(
      MaterialApp(home: Details(catalog, entry, autoLoad: false)),
    );
    await tester.pumpAndSettle();
    expect(catalog.requests, 0);
    await tester.pumpWidget(
      MaterialApp(home: Details(catalog, entry, key: const ValueKey('online'))),
    );
    await tester.pumpAndSettle();
    expect(catalog.requests, 1);
    await tap(tester, '重试加载分集');
    expect(catalog.requests, 2);
    expect(find.text('播放 · 第 1 季 · 第 1 集'), findsOneWidget);
    final episodes = catalog.episodes(entry);
    final second = episodes[1];
    catalog.record(
      Watch(
        second.id,
        second.lines.first,
        const Duration(seconds: 40),
        const Duration(minutes: 20),
        false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('续播 · ${second.info.label}'), findsOneWidget);
    expect(catalog.requests, 2);
    expect(calls, isEmpty);
  });

  test('旧规则只读取唯一明文播放器配置，忽略下一集、签名参数和脚本拼接', () async {
    final rule = Source.parse(
      jsonEncode({...source.data, 'preferSitePlayer': true}),
    ).rule!;
    final line = Binding({'url': 'https://media.example.org/watch/1'});
    Future<String> resolve(String data) => rule.resolve(
      line,
      (_) async => '<script>var player_aaaa=$data</script>',
    );
    expect(
      await resolve('{"encrypt":0,"url":"/1.m3u8","url_next":"/2.m3u8"};'),
      'https://media.example.org/1.m3u8',
    );
    for (final raw in [
      '{"encrypt":1,"url":"/1.mp4"}',
      '{"url":"/1.mp4?token=temp"}',
      '{"url":"/1.mp4"};run()',
      '{"url":"http://media.example.org/1.mp4"}',
      '{"url":"https://other.example.org/1.mp4"}',
      '{"url":"https://user@media.example.org/1.mp4"}',
    ]) {
      await expectLater(resolve(raw), throwsFormatException);
    }
  });

  testWidgets('临时解析只使用独立通道，命中后立即关闭并保留临时格式与请求头，忽略已取消返回', (tester) async {
    final page = Uri.parse('https://media.example.org/watch');
    source = Source.parse(
      jsonEncode({...source.data, 'preferSitePlayer': true}),
    );
    const media = 'https://cdn.example.org/stream/1?sign=abc';
    final pending = Completer<Object?>();
    var wait = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'resource') {
        return wait
            ? pending.future
            : {
                'url': media,
                'format': 'hls',
                'referer': 'https://player.example.org/',
                'userAgent': 'Mozilla/5.0',
              };
      }
      return null;
    });
    final first = NativeMediaResolver().resolve(source, page);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final resolved = await first;
    expect(resolved?.uri, Uri.parse(media));
    expect(resolved?.isHls, isTrue);
    expect(resolved?.headers, {
      'Referer': 'https://player.example.org/',
      'User-Agent': 'Mozilla/5.0',
    });
    expect(calls.map((c) => c.method), ['resolve', 'resource', 'close']);
    expect(calls.first.arguments['url'], page.toString());
    final next = NativeMediaResolver();
    wait = true;
    final last = next.resolve(source, page);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await next.close();
    pending.complete(media);
    await tester.pump();
    expect(await last, isNull);
    expect(calls.where((c) => c.method == 'close'), hasLength(2));
    expect(calls.first.arguments['id'], isNot(calls.last.arguments['id']));
  });

  testWidgets('动态视频允许临时查询参数与公开 CDN，拒绝内网、片段、账号信息和非法头', (tester) async {
    const origin = 'https://cdn.example.org';
    final page = Uri.parse('https://media.example.org/watch');
    final s = Source.parse(
      jsonEncode({...source.data, 'preferSitePlayer': true}),
    );
    Future<ResolvedMedia?> probe(Object value) async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'resource' ? value : null,
      );
      final result = NativeMediaResolver().resolve(s, page);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      return result;
    }

    const signed = '$origin/playlist?token=x&exp=1';
    final ok = await probe({
      'url': signed,
      'format': 'hls',
      'referer': 'http://127.0.0.1/bad',
      'userAgent': 'Agent\r\nInjected',
    });
    expect(ok?.uri, Uri.parse(signed));
    expect(ok?.isHls, isTrue);
    expect(ok?.headers, isEmpty);
    for (final bad in [
      'http://cdn.example.org/a.m3u8',
      '$origin/a.m3u8#frag',
      'https://localhost/a.mp4',
      'https://127.0.0.1/a.mp4',
      'https://192.168.1.10/a.mp4',
      'https://user@cdn.example.org/a.mp4',
      page.toString(),
    ]) {
      expect(await probe(bad), isNull);
    }
  });

  test('旧网页优先字段只接受布尔值', () {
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

  test('原生播放器默认只接收当前站点无参数 HTTPS 媒体', () {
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

  test('固定媒体来源只授权手动转交，切换规则模式时清除授权', () {
    const origin = 'https://cdn.example.org';
    final draft = RuleDraft(source.data)..set('siteMediaOrigin', '$origin/');
    final configured = Source.parse(jsonEncode(draft.build()));
    expect(configured.domains, contains(origin));
    expect(configured.rule!.origins, isNot(contains(origin)));
    expect(configured.rule!.siteMediaOrigin, origin);
    expect(
      siteDestination(
        configured,
        line: Binding({'source': configured.id, 'url': '$origin/watch'}),
      ),
      isNull,
    );
    for (final bad in [
      null,
      1,
      '',
      'http://cdn.example.org',
      'https://*.example.org',
      'https://user@cdn.example.org',
      '$origin:8443',
      '$origin/a/..',
      '$origin/path',
      '$origin?secret=1',
      '$origin#f',
      'https://localhost',
      'https://127.0.0.1',
      'https://[::1]',
      'https://intranet.local',
    ]) {
      expect(
        () =>
            Source.parse(jsonEncode({...source.data, 'siteMediaOrigin': bad})),
        throwsFormatException,
      );
    }
    draft.set('@playback', 'direct');
    expect(draft.build(), isNot(contains('siteMediaOrigin')));
  });

  test('跨站媒体严格匹配完整来源，拒绝参数、片段和相似域名', () {
    const origin = 'https://cdn.example.org';
    final page = Uri.parse('https://media.example.org/show');
    Uri? check(String raw) => publicSiteMedia(page, raw, mediaOrigin: origin);
    for (final ext in ['mp4', 'm3u8', 'M4V', 'webm']) {
      expect(check('$origin/file.$ext'), Uri.parse('$origin/file.$ext'));
    }
    for (final address in [
      '$origin.evil.example/file.mp4',
      '$origin:9443/file.mp4',
      'https://user@cdn.example.org/file.mp4',
      '$origin/file.mp4?token=one',
      '$origin/list.m3u8#secret',
      '$origin/video.ts',
      '$origin/file.mp4?',
      'https://sub.cdn.example.org/file.mp4',
    ]) {
      expect(check(address), isNull);
    }
  });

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

  testWidgets('仅在当前来源声明媒体域名时转交，异常结果和超时允许重试', (tester) async {
    const origin = 'https://cdn.example.org';
    source = Source.parse(
      jsonEncode({...source.data, 'siteMediaOrigin': origin}),
    );
    lib.install(source);
    final answers = <Uri?>[];
    await start(tester, results: answers);
    final button = find.byTooltip('切换到原生播放器');
    for (final invalid in [
      false,
      '{',
      '[]',
      jsonEncode('$origin/v.mp4?token=x'),
    ]) {
      video = () async => invalid;
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('未找到唯一'), findsOneWidget);
      expect(answers, isEmpty);
    }
    final pending = Completer<String?>();
    video = () => pending.future;
    await tester.tap(button);
    await tester.pump();
    await tester.tap(find.byTooltip('刷新网页'));
    await tester.tap(find.byTooltip('网页后退'));
    expect(calls.where((c) => {'reload', 'back'}.contains(c.method)), isEmpty);
    await tester.pump(const Duration(seconds: 5));
    pending.complete(jsonEncode('$origin/old.mp4'));
    await tester.pumpAndSettle();
    expect(answers, isEmpty);
    video = () async => jsonEncode('$origin/new.m3u8');
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(answers, [Uri.parse('$origin/new.m3u8')]);
    expect(lib.history, isEmpty);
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

  testWidgets('WebView 缺少独立配置能力时提示原因，只有手动点按才打开原始分集页', (tester) async {
    const browser = MethodChannel('app.starveil/video_page');
    final requests = <MethodCall>[];
    messenger.setMockMethodCallHandler(browser, (call) async {
      requests.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(browser, null));
    open = () async => throw PlatformException(code: 'unsupported');
    await start(tester);
    expect(find.textContaining('不支持独立网页环境'), findsOneWidget);
    expect(find.textContaining('private=1'), findsNothing);
    expect(requests, isEmpty);
    expect(calls.map((c) => c.method), ['open', 'close']);
    await tap(tester, '打开浏览器');
    expect(requests.single.method, 'openBrowser');
    expect(requests.single.arguments, {'url': calls.first.arguments['url']});
    lib.enable(source.id, false);
    await tester.pumpAndSettle();
    expect(find.text('打开浏览器'), findsNothing);
    expect(find.text('原站'), findsOneWidget);
    expect(requests, hasLength(1));
    expect(lib.history, isEmpty);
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

  testWidgets('后台释放后手动重开使用新视图，忽略旧页迟到的媒体', (tester) async {
    final pending = Completer<String?>();
    video = () => pending.future;
    final answers = <Uri?>[];
    await start(tester, results: answers);
    final first = calls.single.arguments['id'];
    await tester.tap(find.byTooltip('切换到原生播放器'));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'close'), hasLength(1));
    await tap(tester, '重新打开');
    final next = calls.last;
    expect(next.method, 'open');
    expect(next.arguments['id'], isNot(first));
    expect(next.arguments['profile'], siteProfile(source));
    pending.complete(jsonEncode('https://media.example.org/old.mp4'));
    await tester.pumpAndSettle();
    expect(answers, isEmpty);
    await tester.tap(find.byTooltip('关闭网页'));
    await tester.pumpAndSettle();
    expect(calls.last.arguments['id'], next.arguments['id']);
    expect(answers, [null]);
  });
}

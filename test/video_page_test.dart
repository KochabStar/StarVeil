import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/rule_debug.dart';
import 'package:starveil/video_page.dart';

import 'rule_request_test.dart' show pageSamples;
import 'rules_test.dart' show fixture;

const channel = MethodChannel('app.starveil/video_page');
const script = '<video></video><script>const name = "测试页";</script>';
final line = Binding({'url': 'https://media.example.org/watch/1?q=private'});

Future<UnresolvedVideoPage> unresolved(Source s, [String html = script]) async {
  try {
    await s.rule!.resolve(line, (_) async => html);
  } on UnresolvedVideoPage catch (page) {
    return page;
  }
  fail('未识别出需授权的播放页');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late Source source;
  late Future<String?> Function() read;
  setUp(() {
    source = fixture('xpath');
    read = () async => jsonEncode('../media/1.mp4?x=1&y=2');
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'read' ? await read() : null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('只在默认解析无结果且有内联脚本时提供手动入口，禁用标记优先', () async {
    final rule = source.rule!;
    expect(
      await rule.resolve(
        line,
        (_) async => '$script<video src="/v.mp4"></video>',
      ),
      'https://media.example.org/v.mp4',
    );
    final otherFailure = isA<FormatException>().having(
      (e) => e is UnresolvedVideoPage,
      'manual',
      false,
    );
    for (final html in [
      '<script src="remote.js"></script>',
      '<script type="application/json">{"name":"demo"}</script>',
      '<script> </script>',
      '<p>not available</p>',
    ]) {
      await expectLater(
        rule.resolve(line, (_) async => html),
        throwsA(otherFailure),
      );
    }
    for (final extra in [
      {'useWebview': false},
      {'playSelector': 'video#main'},
      {
        'playApiConfig': {'urlPath': r'$.url'},
      },
    ]) {
      final custom = Source.parse(jsonEncode({...source.data, ...extra}));
      expect(custom.rule!.offersWebView, isFalse);
      await expectLater(
        custom.rule!.resolve(line, (_) async => script),
        throwsA(otherFailure),
      );
    }
    final page = await unresolved(source);
    expect(page.toString(), isNot(contains('private')));
    expect(page.toString(), isNot(contains('测试页')));
    expect(calls, isEmpty);
  });

  test('离线调试提示到播放器操作，不打开 WebView 或输出脚本与地址', () async {
    final debug = RuleDebugger.offline(source);
    addTearDown(debug.dispose);
    await debug.run(
      RuleStep.search,
      throughResolve: true,
      samples: {...pageSamples, RuleStep.resolve: script},
    );
    final result = debug.results[RuleStep.resolve]!;
    expect(result.state, CheckState.failed);
    expect(result.message, contains('网页解析'));
    expect(result.message, isNot(contains('测试页')));
    expect(debug.mediaHost, isNull);
    expect(calls, isEmpty);
  });

  test('脚本结果按播放页解析，仅允许同源 HTTPS 地址', () async {
    final page = await unresolved(source);
    expect(
      page.media('../media/1.mp4'),
      'https://media.example.org/media/1.mp4',
    );
    for (final value in [
      '',
      '  ',
      '#current',
      line.url,
      'blob:invalid',
      'file:///v.mp4',
      'data:video/mp4;base64,',
      'http://media.example.org/1.mp4',
      '//example.org/1.mp4',
      'https://media.example.org:444/1.mp4',
      'https://name@media.example.org/1.mp4',
      '/a\nb',
      'x' * 8193,
    ]) {
      expect(() => page.media(value), throwsFormatException);
    }
  });

  test('超限或含空字节的页面不会传到原生端', () async {
    for (final text in ['\x00', '剧' * 350000]) {
      final page = await unresolved(source, '$script$text');
      await expectLater(
        VideoPageResolver().resolve(page),
        throwsFormatException,
      );
    }
    expect(calls, isEmpty);
  });

  test('引擎不可用时显示简短提示，并释放本次请求', () async {
    read = () async =>
        throw PlatformException(code: 'unavailable', message: 'private');
    final page = await unresolved(source);
    await expectLater(
      VideoPageResolver().resolve(page),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          isNot(contains('private')),
        ),
      ),
    );
    expect(calls.map((c) => c.method), ['open', 'read', 'close']);
  });

  testWidgets('超时关闭引擎，迟到的返回值不会触发下一轮读取', (tester) async {
    final pending = Completer<String>();
    read = () => pending.future;
    final page = await unresolved(source);
    final result = expectLater(
      VideoPageResolver().resolve(page),
      throwsFormatException,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 11));
    await result;
    pending.complete('null');
    await tester.pump(const Duration(seconds: 1));
    expect(calls.map((c) => c.method), ['open', 'read', 'close']);
  });

  Future<Library> dialog(WidgetTester tester, List<String?> answers) async {
    final lib = Library(sqlite3.openInMemory())..install(source);
    addTearDown(lib.dispose);
    final page = await unresolved(source);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () async {
                answers.add(await showVideoPage(c, lib, source, page));
              },
              child: const Text('网页解析'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('网页解析'));
    await tester.pumpAndSettle();
    return lib;
  }

  testWidgets('窄屏授权框仅显示来源，取消不打开，再授权只运行一次', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final answers = <String?>[];
    final lib = await dialog(tester, answers);
    expect(find.text('https://media.example.org'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    expect(find.textContaining('测试页'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('网页解析'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('仅本次允许'));
    await tester.pumpAndSettle();
    expect(answers, [null, 'https://media.example.org/media/1.mp4?x=1&y=2']);
    expect(calls.map((c) => c.method), ['open', 'read', 'close']);
    expect(calls.map((c) => c.arguments['id']).toSet(), hasLength(1));
    final html = calls.first.arguments['html'] as String;
    expect(
      html.indexOf('Content-Security-Policy'),
      lessThan(html.indexOf(script)),
    );
    expect(html, contains("connect-src 'none'"));
    expect(lib.history, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final action in ['停用', '替换', '后台', '取消', '返回']) {
    testWidgets('请求期间$action会释放页面并忽略迟到结果', (tester) async {
      final pending = Completer<String>();
      read = () => pending.future;
      final answers = <String?>[];
      final lib = await dialog(tester, answers);
      await tester.tap(find.text('仅本次允许'));
      await tester.pump();
      expect(find.text('正在解析播放页'), findsOneWidget);
      switch (action) {
        case '停用':
          lib.enable(source.id, false);
        case '替换':
          lib.install(fixture('xpath'));
        case '后台':
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        case '取消':
          await tester.tap(find.text('取消'));
        case '返回':
          await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
      pending.complete('"/ignored.mp4"');
      await tester.pumpAndSettle();
      expect(calls.map((c) => c.method), ['open', 'read', 'close']);
      expect(answers, [null]);
      expect(tester.takeException(), isNull);
    });
  }
}

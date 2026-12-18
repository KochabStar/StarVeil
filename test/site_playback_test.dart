import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart' show SearchPage;
import 'package:starveil/rule_debug.dart';
import 'package:starveil/rule_draft.dart';
import 'package:starveil/site_browser.dart';
import 'package:starveil/video_page.dart';

import 'rule_request_test.dart' show pageSamples;
import 'rules_test.dart' show fixture;
import 'support/rule_http.dart';
import 'video_page_test.dart' show channel, line, unresolved;

Source framed([Json extra = const {}]) => Source.parse(
  jsonEncode({
    ...fixture('xpath').data,
    'playFrameSelector': '#player iframe',
    ...extra,
  }),
);

const wrapper = '<div id="player"><iframe src="/embed/watch"></iframe></div>';
const video = '<video src="one.mp4"></video>';

class _RestrictedLibrary extends Library {
  _RestrictedLibrary() : super(sqlite3.openInMemory());
  int requests = 0;
  @override
  Future<List<Binding>> searchSource(
    Source source,
    String query, {
    ReadRule read = readRule,
  }) => super.searchSource(
    source,
    query,
    read: (request) async {
      requests++;
      if (requests == 1) throw const RuleAccessException('站点要求手动验证');
      return '<article class="work"><h3><a href="/show">样本</a></h3></article>';
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('单层 iframe 相对于子页面解析，跳过其他区域的框架', () async {
    final rule = framed().rule!;
    final requests = <String>[];
    final url = await rule.resolve(line, (req) async {
      requests.add(req.uri.path);
      return requests.length == 1
          ? '<iframe src="/ad"></iframe>$wrapper'
          : video;
    });
    expect(requests, ['/watch/1', '/embed/watch']);
    expect(url, 'https://media.example.org/embed/one.mp4');
    expect(
      await rule.resolve(
        line,
        (_) async => '<div id="player"><iframe src="about:blank" data-src="/episode.mp4"></iframe></div>',
      ),
      'https://media.example.org/episode.mp4',
    );
  });

  test('srcdoc 和内嵌 JSON 解析共用内层解析器，不读取其他地址', () async {
    final rule = framed({
      'playSelector': 'script#data',
      'playJsonPath': r'$.media',
    }).rule!;
    var calls = 0;
    final url = await rule.resolve(line, (_) async {
      calls++;
      return '''<div id="player"><iframe src="https://other.example/" srcdoc='<script id="data">{"media":"./m.mp4"}</script>'></iframe></div>''';
    });
    expect(calls, 1);
    expect(url, 'https://media.example.org/watch/m.mp4');
  });

  test('跨域、账号信息、非 HTTPS、同页和非 iframe 均不触发第二次请求', () async {
    final rule = framed().rule!;
    for (final path in [
      'https://other.example.org/f',
      '//media.example.org:444/f',
      'https://name@media.example.org/f',
      'http://media.example.org/f',
      'javascript:void(0)',
      'data:text/html,foo',
      'file:///file',
      '/watch/1?q=private#x',
      '#here',
    ]) {
      var calls = 0;
      await expectLater(
        rule.resolve(line, (_) async {
          calls++;
          return wrapper.replaceFirst('/embed/watch', path);
        }),
        throwsFormatException,
      );
      expect(calls, 1);
    }
    final other = framed({'playFrameSelector': 'a'}).rule!;
    await expectLater(
      other.resolve(line, (_) async => '<a src="/watch">link</a>'),
      throwsFormatException,
    );
  });

  test('内层不能递归请求，显式解析模式不能冲突，切换后清除旧字段', () async {
    var calls = 0;
    final s = framed();
    await expectLater(
      s.rule!.resolve(line, (_) async {
        calls++;
        return wrapper;
      }),
      throwsFormatException,
    );
    expect(calls, 2);
    expect(() => framed({'directMedia': true}), throwsFormatException);
    expect(
      () => framed({
        'playApiConfig': {'urlPath': r'$.url'},
      }),
      throwsFormatException,
    );
    expect(
      () => framed({'playFrameSelector': 'iframe['}),
      throwsFormatException,
    );
    final draft = RuleDraft(s.data)..set('@playback', 'direct');
    expect(draft.build().containsKey('playFrameSelector'), isFalse);
  });

  test('离线试调分开读取外层和内层样本，提供命中数', () async {
    final debug = RuleDebugger.offline(framed());
    addTearDown(debug.dispose);
    await debug.run(
      RuleStep.search,
      throughResolve: true,
      playPageSample: wrapper,
      samples: {...pageSamples, RuleStep.resolve: video},
    );
    final result = debug.results[RuleStep.resolve]!;
    expect(result.state, CheckState.passed);
    expect(result.matches['playFrameSelector'], 1);
    expect(result.message, contains('内嵌播放器'));
    expect(debug.mediaHost, isNull);
  });

  test('不带显式规则时单个同源框架须手动许可，不能用外层地址授权其他域', () async {
    final s = fixture('xpath');
    final page = await unresolved(s, wrapper);
    expect(page.frame?.origin, 'https://media.example.org');
    var calls = 0;
    final url = await VideoPageResolver().resolve(
      page,
      read: (req) async {
        calls++;
        expect(req.uri.path, '/embed/watch');
        return video;
      },
    );
    expect(url, 'https://media.example.org/embed/one.mp4');
    expect(calls, 1);
    for (final html in [
      wrapper + wrapper,
      wrapper.replaceFirst('/embed/watch', '//other.example/watch'),
    ]) {
      await expectLater(
        s.rule!.resolve(line, (_) async => html),
        throwsA(
          isA<FormatException>().having(
            (e) => e is UnresolvedVideoPage,
            '手动入口',
            false,
          ),
        ),
      );
    }
  });

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  testWidgets('搜索失败可手动打开首页，浏览器返回后才由用户决定是否重试', (tester) async {
    final source = fixture('xpath');
    final lib = _RestrictedLibrary()..install(source);
    addTearDown(lib.dispose);
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SearchPage(lib))));
    await tester.enterText(find.byType(TextField), '样本');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.textContaining('站点要求手动验证'), findsOneWidget);
    await tester.tap(find.text('打开原站'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('打开浏览器'));
    await tester.pumpAndSettle();
    expect(calls.single.arguments, {'url': 'https://media.example.org/'});
    expect(lib.requests, 1);
    await tester.tap(find.textContaining('站点要求手动验证'));
    await tester.pumpAndSettle();
    expect(lib.requests, 2);
    expect(find.text('打开原站'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('固定 iframe 来源只用于读取子页面，不能扩展其他页面或跟随任意站点', () async {
    const origin = 'https://player.example.org';
    final s = framed({'playFrameOrigin': origin});
    expect(s.domains, contains(origin));
    expect(s.rule!.origins, isNot(contains(origin)));
    final calls = <String>[];
    final url = await s.rule!.resolve(line, (request) async {
      calls.add(request.uri.origin);
      return calls.length == 1
          ? wrapper.replaceFirst('/embed', '$origin/embed')
          : video;
    });
    expect(calls, ['https://media.example.org', origin]);
    expect(url, '$origin/embed/one.mp4');
    for (final path in [
      '/embed',
      'https://player.example.org:8443/embed',
      'https://other.example.org/embed',
    ]) {
      var count = 0;
      await expectLater(
        s.rule!.resolve(line, (_) async {
          count++;
          return wrapper.replaceFirst('/embed', path);
        }),
        throwsFormatException,
      );
      expect(count, 1);
    }
    await expectLater(
      s.rule!.resolve(
        Binding({'url': '$origin/parent'}),
        (_) async => fail('不能请求外层页面'),
      ),
      throwsFormatException,
    );
    for (final invalid in [
      'http://player.example.org',
      '$origin/path',
      '$origin?x=y',
      '$origin#fragment',
      'https://user@player.example.org',
      'https://*.example.org',
    ]) {
      expect(() => framed({'playFrameOrigin': invalid}), throwsFormatException);
    }
    expect(
      () => framed({'playFrameOrigin': origin, 'playFrameSelector': null}),
      throwsFormatException,
    );
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('动态框架拒绝跨域且不请求，关闭后丢弃迟到的内层页面', () async {
    var target = 'https://other.example/watch';
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'read' ? jsonEncode(target) : null;
    });
    final page = await unresolved(
      framed(),
      '<script>document.createElement("iframe")</script>',
    );
    expect(page.needsFrame, isTrue);
    await expectLater(
      VideoPageResolver().resolve(page, read: (_) async => fail('意外请求')),
      throwsFormatException,
    );
    expect(calls, ['open', 'read', 'close']);
    target = '/embed/watch';
    final resolver = VideoPageResolver();
    final waiting = Completer<void>();
    final data = Completer<String>();
    final done = expectLater(
      resolver.resolve(
        page,
        read: (_) async {
          waiting.complete();
          return data.future;
        },
      ),
      throwsFormatException,
    );
    await waiting.future;
    await resolver.close();
    data.complete('<script>document.createElement("video")</script>');
    await done;
    expect(calls, ['open', 'read', 'close', 'open', 'read', 'close']);
  });

  test('区分普通拒绝、验证页、登录跳转与公开页面，不输出响应内容', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final response = req.response;
      response.headers.contentType = ContentType.html;
      switch (req.uri.path) {
        case '/deny':
          response.statusCode = 403;
          response.headers.set('Server', 'cloudflare');
        case '/cf':
          response.headers.set('cf-mitigated', 'challenge');
        case '/cf-body':
          response.statusCode = 403;
          response.write(
            '<script>window._cf_chl_opt={}</script><script src="/cdn-cgi/challenge-platform/test"></script>',
          );
        case '/redirect':
          response.statusCode = 302;
          response.headers.set('Location', '/login?to=private');
        case '/login':
          response.write('<title>登录</title><input type="password">');
        case '/api':
          response.write('{"msg":"请先登录"}');
        case '/check':
          response.write('<title>安全验证</title>');
        default:
          response.write('<a href="/login">登录</a>$video');
      }
      response.write(req.uri.path == '/api' ? '' : '<!--private-->');
      await response.close();
    });
    await HttpOverrides.runWithHttpOverrides(() async {
      Future<String> request(String path) => readRule(
        RuleRequest.get(Uri.parse('https://media.example.org/$path')),
      );
      for (final item in {
        'deny': '站点拒绝访问（HTTP 403）',
        'cf': '站点要求 Cloudflare 验证',
        'cf-body': '站点要求 Cloudflare 验证',
        'login': '站点要求登录或身份认证',
        'redirect': '站点要求登录或身份认证',
        'api': '站点要求登录或身份认证',
        'check': '站点要求手动验证',
      }.entries) {
        await expectLater(
          request(item.key),
          throwsA(
            isA<RuleAccessException>().having(
              (e) => e.message,
              '提示',
              item.value,
            ),
          ),
        );
      }
      expect(await request('normal'), contains(video));
    }, LocalRuleHttp(server.port));
  });

  test('原站入口不打开其他来源、直链、账号地址或非网页协议', () {
    final s = framed();
    expect(siteDestination(s).toString(), 'https://media.example.org/');
    Binding binding(String url) => Binding({'source': s.id, 'url': url});
    expect(siteDestination(s, line: binding(line.url)).toString(), line.url);
    for (final address in [
      'file:///tmp/foo',
      'javascript:alert(1)',
      'http://media.example.org',
      'https://other.example.org/',
      'https://test@media.example.org/',
      'https://media.example.org/a.m3u8?src=1',
    ]) {
      expect(siteDestination(s, line: binding(address)), isNull);
    }
    expect(
      siteDestination(s, line: Binding({'source': 'another', 'url': line.url})),
      isNull,
    );
  });

  testWidgets('浏览器仅在确认且来源仍然有效时打开，不显示参数或带回登录状态', (tester) async {
    final s = framed();
    final lib = Library(sqlite3.openInMemory())..install(s);
    addTearDown(lib.dispose);
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => showSourceSite(
                c,
                lib,
                s,
                line: Binding({'source': s.id, 'url': line.url}),
              ),
              child: const Text('原站播放'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('原站播放');
    expect(find.textContaining('private'), findsNothing);
    expect(find.text('https://media.example.org'), findsOneWidget);
    await tap('取消');
    expect(calls, isEmpty);
    await tap('原站播放');
    await tap('打开浏览器');
    expect(calls.single.method, 'openBrowser');
    expect(calls.single.arguments, {'url': line.url});
    await tap('原站播放');
    lib.install(framed());
    await tap('打开浏览器');
    expect(calls, hasLength(1));
    expect(lib.history, isEmpty);
  });
}

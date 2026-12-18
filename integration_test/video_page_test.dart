import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/player.dart';
import 'package:starveil/video_page.dart';

const crossOrigin = '''<video></video><script>
  document.querySelector('video').src = 'https://other.example.org/video.mp4';
</script>''';

// 播放器经由真实规则读取本地样本。跨站结果必须在交给媒体内核之前被拒绝。
class _SampleLibrary extends Library {
  _SampleLibrary() : super(sqlite3.openInMemory());
  final calls = <String>[];

  @override
  Future<String> address(Binding b) {
    calls.add(b.url);
    return sources[b.source]!.rule!.resolve(
      b,
      (request) async =>
          request.uri.path == '/watch/1' ? crossOrigin : '<p>empty</p>',
    );
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final supported = Platform.isWindows || Platform.isAndroid;
  late Source source;
  late Binding first;
  setUp(() async {
    final data = jsonDecode(
      await rootBundle.loadString('examples/play-page.json'),
    ) as Json;
    data.remove('playApiConfig');
    data.remove('playAttribute');
    data.remove('playSelector');
    source = Source.parse(jsonEncode(data));
    first = Binding.fromRule(source.id, source.name, {
      'title': '本机样本',
      'id': '1',
      'episode': 1,
      'series': 'local',
      'cut': 'TV',
      'url': 'https://media.example.org/watch/1',
    });
  });

  Future<UnresolvedVideoPage> sample(String html) async {
    try {
      await source.rule!.resolve(first, (_) async => html);
    } on UnresolvedVideoPage catch (page) {
      return page;
    }
    fail('应当返回需要确认的播放页');
  }

  testWidgets('内联脚本生成同源 iframe，内层脚本继续解析且不访问外部资源', (tester) async {
    source = Source.parse(
      jsonEncode({
        ...source.data,
        'playFrameSelector': '#container iframe[data-player="main"]',
      }),
    );
    final page = await sample('''
      <div id="container"></div><script>
        const frame = document.createElement('iframe');
        frame.dataset.player='main';
        frame.src='/embed/1';
        document.getElementById('container').appendChild(frame);
      </script>''');
    final requests = <Uri>[];
    final media = await VideoPageResolver().resolve(
      page,
      read: (request) async {
        requests.add(request.uri);
        return '''<video></video><script>
        document.querySelector('video').src='episode.mp4';
      </script>''';
      },
    );
    expect(requests, [Uri.parse('https://media.example.org/embed/1')]);
    expect(media, 'https://media.example.org/embed/episode.mp4');
  }, skip: !supported);

  testWidgets('系统 WebView 运行延迟创建视频元素的页面，关闭后不复用上一页地址', (tester) async {
    for (final number in [1, 2]) {
      final page = await sample('''
        <div id="root"></div><script>
        setTimeout(() => {
          const video = document.createElement('video');
          const source = document.createElement('source');
          source.setAttribute('src', '../stream/' + $number + '.m3u8');
          video.appendChild(source);
          document.getElementById('root').appendChild(video);
        }, 180);
        </script>''');
      expect(
        await VideoPageResolver().resolve(page),
        'https://media.example.org/stream/$number.m3u8',
      );
    }
  }, skip: !supported);

  testWidgets('内存页面无法请求外部资源，跳转不离开初始文档', (tester) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((r) async {
      requests++;
      await r.response.close();
    });
    final page = await sample('''
      <video></video><script>
      const url = 'http://127.0.0.1:${server.port}/test';
      fetch(url).catch(() => {
        try { location.href = url; } catch (_) {}
        setTimeout(() => document.querySelector('video').src = '/ready.mp4', 400);
      });
      </script>''');
    expect(
      await VideoPageResolver().resolve(page),
      'https://media.example.org/ready.mp4',
    );
    expect(requests, 0);
  }, skip: !supported);

  testWidgets('播放器尝试同版换线后仍能手动解析，取消不运行，授权后拒绝跨站视频', (tester) async {
    final lib = _SampleLibrary()..install(source);
    addTearDown(lib.dispose);
    final second = Binding({
      ...first.data,
      'key': 'second',
      'url': 'https://media.example.org/watch/2',
    });
    await tester.pumpWidget(
      MaterialApp(home: PlayerPage(lib, Episode(first, [first, second]))),
    );
    Future<void> waitFor(String title) async {
      for (var i = 0; i < 75 && find.text(title).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 180));
      }
      expect(find.text(title), findsOneWidget);
    }

    Future<void> tap(String title) async {
      await tester.ensureVisible(find.text(title));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pump(const Duration(milliseconds: 400));
    }

    await waitFor('网页解析');
    expect(lib.calls, [first.url, second.url]);
    await tap('网页解析');
    await waitFor('仅本次允许');
    await tap('取消');
    await tap('网页解析');
    await tap('仅本次允许');
    await waitFor('网页解析仅接受与播放页同源的 HTTPS 视频');
    await tap('取消');
    expect(lib.calls, hasLength(2));
    expect(lib.history, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 350));
  }, skip: !supported);
}

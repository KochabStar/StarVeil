import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/site_player.dart';

import 'site_native.dart';

const channel = MethodChannel('app.starveil/site_player');
const samplePath = String.fromEnvironment('SAMPLE');
final skipSample = !Platform.isWindows || !kDebugMode || samplePath.isEmpty;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  late Library lib;
  late Uri origin;
  final signals = <String>[];
  setUp(() async {
    lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final media = await File(samplePath).readAsBytes();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    origin = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((request) async {
      final res = request.response;
      final path = request.uri.path;
      res.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      res.headers.contentType = ContentType.html;
      try {
        switch (path) {
          case '/seed':
          case '/check':
            res.write('''<!doctype html><script>
            if(location.pathname==='/seed')localStorage.setItem('fixture','yes');
            fetch(localStorage.getItem('fixture')==='yes'?'/saved':'/empty');
            </script><script src="/load.js"></script>''');
          case '/load.js':
            res.headers.contentType = ContentType.parse(
              'application/javascript',
            );
            res.write('''addEventListener('load',()=>{
              const f=document.createElement('iframe');
              f.src='/embed'; document.body.appendChild(f);
            });''');
          case '/embed':
            res.write('''<!doctype html><video muted autoplay playsinline src="/sample.mp4"></video>
              <script>
              const v=document.querySelector('video');
              v.onerror=()=>fetch('/failed');
              v.requestVideoFrameCallback(()=>{
                fetch('/first');
                v.requestVideoFrameCallback((_,meta)=>{
                  if(meta.mediaTime>0 && v.videoWidth>0)fetch('/playing');
                });
              });
              </script>''');
          case '/sample.mp4':
            res.headers.contentType = ContentType.parse('video/mp4');
            res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
            final range = request.headers.value('range');
            final from =
                int.tryParse(
                  RegExp(r'^bytes=(\d+)-').firstMatch(range ?? '')?[1] ?? '',
                ) ??
                0;
            if (range != null) {
              res.statusCode = 206;
              res.headers.set(
                HttpHeaders.contentRangeHeader,
                'bytes $from-${media.length - 1}/${media.length}',
              );
            }
            res.contentLength = media.length - from;
            res.add(media.sublist(from));
          case '/sniff-m3u':
            res.write('''<!doctype html><script>
              fetch('/api/stream?sign=ok').then(r=>r.text());
            </script>''');
          case '/api/stream':
            res.headers.contentType = ContentType.text;
            res.write('#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-ENDLIST\n');
          case '/sniff-mp4':
            res.write('''<!doctype html><video muted autoplay playsinline
              src="/sample.mp4?token=abc"></video>''');
          default:
            signals.add(path);
            res.statusCode = 204;
        }
        await res.close();
      } on IOException {
        // 页面关闭时浏览器可能取消尚未完成的分段读取。
      }
    });
  });

  testWidgets('WebView2 加载外部脚本、内层页面及 H.264，确认画面推进和来源隔离', (tester) async {
    Source sample(String id) => Source.parse(
      '''{"name":"$id","baseURL":"https://example.org/","version":"1","searchURL":"/search?q=@keyword","searchList":"//section","searchName":"//a","searchResult":"//a","chapterResult":"//a"}''',
    );
    final a = sample('本地测试甲'), b = sample('本地测试乙');
    lib.install(a);
    lib.install(b);
    Future<void> clear(Source s) => channel
        .invokeMethod<void>('clear', {'profile': siteProfile(s)})
        .timeout(const Duration(seconds: 30));
    Future<void> visit(Source source, String route, String signal) async {
      signals.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: SitePlayer(lib, source, origin.resolve(route), playback: true),
        ),
      );
      for (var i = 0; i < 130; i++) {
        await tester.pump(const Duration(milliseconds: 140));
        if (signals.contains('/failed') ||
            signals.contains('/playing') && signals.contains(signal)) {
          break;
        }
        if (find.text('重新打开').evaluate().isNotEmpty) fail('网页视图初始化失败');
      }
      expect(signals, contains(signal));
      expect(signals, contains('/first'));
      expect(signals, contains('/playing'));
      expect(signals, isNot(contains('/failed')));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
    }

    await clear(a);
    await clear(b);
    await visit(a, '/seed', '/saved');
    await visit(b, '/check', '/empty');
    await visit(a, '/check', '/saved');
    await clear(a);
    await visit(a, '/check', '/empty');
  }, skip: skipSample);

  testWidgets('临时 WebView2 动态嗅探识别无后缀 #EXTM3U 与带参数视频并回传请求头', (tester) async {
    final source = Source.parse(
      '''{"name":"嗅探测试","baseURL":"https://example.org/","version":"1","preferSitePlayer":true,"searchURL":"/search?q=@keyword","searchList":"//section","searchName":"//a","searchResult":"//a","chapterResult":"//a"}''',
    );
    lib.install(source);
    final hls = await NativeMediaResolver().resolve(
      source,
      origin.resolve('/sniff-m3u'),
      allowLoopback: true,
    );
    expect(hls, isNotNull);
    expect(hls!.uri, origin.resolve('/api/stream?sign=ok'));
    expect(hls.isHls, isTrue);
    expect(hls.headers['Referer'], origin.resolve('/sniff-m3u').toString());
    expect(hls.headers['User-Agent'], isNotEmpty);

    final mp4 = await NativeMediaResolver().resolve(
      source,
      origin.resolve('/sniff-mp4'),
      allowLoopback: true,
    );
    expect(mp4, isNotNull);
    expect(mp4!.uri, origin.resolve('/sample.mp4?token=abc'));
    expect(mp4.format, 'video');
    expect(mp4.headers['Referer'], origin.resolve('/sniff-mp4').toString());
  }, skip: skipSample);

  testWidgets('原生转交独立验证首帧、持续播放、分集进度与退出释放', (tester) async {
    final line = Binding.fromRule('fixture', '本地测试', {
      'id': '1',
      'episode': 1,
      'title': '转交样片',
      'series': 'demo',
      'url': 'https://example.org/show/1',
    });
    expect(
      await checkNativePlayback(
        tester,
        lib,
        line,
        origin.resolve('/sample.mp4'),
      ),
      'native-sustained',
    );
  }, skip: skipSample);
}

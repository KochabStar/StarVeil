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
import 'package:starveil/player.dart';
import 'package:starveil/site_player.dart';

const channel = MethodChannel('app.starveil/site_player');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  testWidgets(
    'WebView2 加载外部脚本、内层页面及 H.264，确认画面推进和来源隔离',
    (tester) async {
      final lib = Library(sqlite3.openInMemory());
      addTearDown(lib.dispose);
      Source sample(String id) => Source.parse(
        '''{"name":"$id","baseURL":"https://example.org/","version":"1","searchURL":"/search?q=@keyword","searchList":"//section","searchName":"//a","searchResult":"//a","chapterResult":"//a"}''',
      );
      final a = sample('本地测试甲'), b = sample('本地测试乙');
      lib.install(a);
      lib.install(b);
      final media = await File(const String.fromEnvironment('SAMPLE'))
          .readAsBytes();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final origin = Uri.parse('http://127.0.0.1:${server.port}');
      final signals = <String>[];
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
            default:
              signals.add(path);
              res.statusCode = 204;
          }
          await res.close();
        } on IOException {
          // 页面关闭时浏览器可能取消尚未完成的分段读取。
        }
      });
      Future<void> clear(Source s) =>
          channel.invokeMethod<void>('clear', {'profile': siteProfile(s)});
      Future<void> visit(Source source, String route, String signal) async {
        signals.clear();
        await tester.pumpWidget(
          MaterialApp(
            home: SitePlayer(
              lib,
              source,
              origin.resolve(route),
              playback: true,
            ),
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

      // 使用同一回环样片检查切回后原生端的解码流程，不向真实站点传递登录信息。
      final line = Binding.fromRule(a.id, a.name, {
        'id': '1',
        'episode': 1,
        'title': '回环视频',
        'series': 'demo',
        'url': 'https://example.org/show/1',
      });
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            lib,
            Episode(line, [line]),
            fromSite: (line: line, media: origin.resolve('/sample.mp4')),
          ),
        ),
      );
      for (var i = 0; i < 80 && find.byTooltip('暂停').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 180));
      }
      expect(find.byTooltip('暂停'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1300));
      await tester.tap(find.byTooltip('暂停'));
      await tester.pump(const Duration(milliseconds: 450));
      expect(lib.history[line.item]?.position.inMilliseconds, greaterThan(0));
      expect(lib.history[line.item]!.line.url, line.url);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
    },
    skip:
        !Platform.isWindows ||
        !kDebugMode ||
        const String.fromEnvironment('SAMPLE').isEmpty,
  );
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';

import 'rules_test.dart' show fixture;
import 'rule_request_test.dart' show episodes;

import 'support/rule_http.dart';

void main() {
  late HttpServer server;
  late LocalRuleHttp local;
  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    local = LocalRuleHttp(server.port);
  });
  tearDown(() => server.close(force: true));

  test('真实请求按配置发送 UTF-8 JSON 和表单，播放按需重新读取接口', () async {
    const keyword = '潮汐 + & % / "星"\n🚆', id = '列车 &+%';
    final calls = <String>[];
    var plays = 0;
    server.listen((req) async {
      calls.add('${req.method} ${req.uri.path}');
      final body = await utf8.decoder.bind(req).join();
      expect(req.headers.value('cookie'), isNull);
      final response = req.response;
      response.headers.contentType = ContentType.json;
      switch (req.uri.path) {
        case '/api/search':
          expect(req.headers.value('accept'), 'application/json');
          expect(req.headers.contentType?.mimeType, 'application/json');
          expect(req.uri.hasQuery, isFalse);
          expect(jsonDecode(body), {
            'filter': {'title': keyword},
            'page': 1,
          });
          response.write('{"data":{"items":[{"title":"样本","id":"$id"}]}}');
        case '/api/episodes':
          expect(
            req.headers.contentType?.mimeType,
            'application/x-www-form-urlencoded',
          );
          expect(Uri.splitQueryString(body), {'series': id});
          response.write(episodes);
        case '/api/play':
          expect(req.uri.queryParameters, {
            'page': 'https://media.example.org/watch/1',
            'series': id,
          });
          expect(body, isEmpty);
          response.write('{"data":{"stream":"../media/${++plays}.m3u8"}}');
        default:
          response.statusCode = 404;
      }
      await response.close();
    });
    await HttpOverrides.runWithHttpOverrides(() async {
      final lib = Library(sqlite3.openInMemory());
      addTearDown(lib.dispose);
      final s = fixture('play-api');
      lib.install(s);
      expect(calls, isEmpty);
      final entry = (await lib.searchSource(s, keyword)).single;
      expect(await lib.refresh(entry), isTrue);
      expect(plays, 0);
      final line = lib.episodes(entry).single.info;
      expect(
        await lib.address(line),
        'https://player.example.org/media/1.m3u8',
      );
      expect(
        await lib.address(line),
        'https://player.example.org/media/2.m3u8',
      );
      expect(line.url, 'https://media.example.org/watch/1');
      expect(line.snapshot, isNot(contains('url')));
      lib.enable(s.id, false);
      await expectLater(lib.address(line), throwsFormatException);
      expect(calls, [
        'POST /api/search',
        'POST /api/episodes',
        'GET /api/play',
        'GET /api/play',
      ]);
    }, local);
  });

  test('POST 和 GET 不跟随跳转，响应超过限制停止读取', () async {
    var count = 0;
    server.listen((req) async {
      count++;
      await req.drain<void>();
      final response = req.response;
      if (req.uri.path == '/large') {
        response.add(List.filled(ruleResponseLimit + 1, 97));
      } else {
        response.statusCode = HttpStatus.temporaryRedirect;
        response.headers.set(HttpHeaders.locationHeader, '/other');
      }
      await response.close();
    });
    await HttpOverrides.runWithHttpOverrides(() async {
      for (final s in [fixture('play-api'), fixture('xpath')]) {
        await expectLater(s.lookup('星'), throwsA(isA<HttpException>()));
      }
      await expectLater(
        readRule(RuleRequest.get(Uri.parse('https://media.example.org/large'))),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            '响应超过 2 MB',
          ),
        ),
      );
      expect(count, 3);
    }, local);
  });

  test('来源替换后忽略迟到的播放地址', () async {
    final pending = Completer<HttpResponse>();
    server.listen((r) => pending.complete(r.response));
    await HttpOverrides.runWithHttpOverrides(() async {
      final lib = Library(sqlite3.openInMemory());
      addTearDown(lib.dispose);
      final s = fixture('play-api');
      lib.install(s);
      final line = Binding({
        'source': s.id,
        'url': 'https://media.example.org/watch/1',
      });
      final result = expectLater(lib.address(line), throwsFormatException);
      final res = await pending.future;
      lib.install(fixture('play-api'));
      res.write('{"data":{"stream":"/stream.m3u8"}}');
      await res.close();
      await result;
    }, local);
  });
}

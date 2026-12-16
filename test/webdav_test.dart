import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starveil/backup.dart';
import 'package:starveil/webdav.dart';

void main() {
  test('仅接受无凭据和无参数的 HTTPS 目录，固定使用同一个文件名', () {
    for (final url in [
      'http://example.org/dav',
      'https://user:pass@example.org/',
      'https://example.org/?key=123',
      'https://example.org/dav#part',
      'file:///C:/backup',
      'http://127.0.0.1:8000',
    ]) {
      expect(() => WebDavFile(url), throwsFormatException);
    }
    expect(
      WebDavFile('https://example.org/a%20b/').uri.toString(),
      'https://example.org/a%20b/starveil-v1.json',
    );
    expect(
      WebDavFile('https://example.org').uri.toString(),
      'https://example.org/starveil-v1.json',
    );
  });

  group('本机 WebDAV', () {
    late HttpServer server;
    late WebDavFile file;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      file = WebDavFile(
        'http://127.0.0.1:${server.port}/dav',
        allowLoopback: true,
        username: 'alice',
        password: 'sample',
      );
    });
    tearDown(() => server.close(force: true));

    test('PUT 上传后可通过 GET 原样读回，认证信息不写入文件', () async {
      final requests = <String>[];
      List<int> content = [];
      server.listen((request) async {
        requests.add(request.method);
        expect(request.uri.path, '/dav/starveil-v1.json');
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Basic ${base64Encode(utf8.encode('alice:sample'))}',
        );
        if (request.method == 'PUT') {
          content = await request.fold<List<int>>(
            [],
            (buffer, block) => buffer..addAll(block),
          );
          request.response.statusCode = 201;
        } else {
          request.response.add(content);
        }
        await request.response.close();
      });
      final snapshot = BackupSnapshot.capture({
        (category: 'preference', id: jsonEncode(['bgm:10', 1, 'regular'])):
            jsonEncode('rail'),
      });
      await file.upload(snapshot);
      final restored = await file.download();
      expect(restored.rows, snapshot.rows);
      expect(restored.created, snapshot.created);
      expect(utf8.decode(content), isNot(contains('sample')));
      expect(requests, ['PUT', 'GET']);
    });

    test('拒绝跳转、认证失败和不存在的文件，不跟随重定向', () async {
      int calls = 0;
      server.listen((request) async {
        final status = [302, 401, 404][calls++];
        request.response.statusCode = status;
        if (status == 302) {
          request.response.headers.set('location', '/different');
        }
        await request.response.close();
      });
      for (final message in ['跳转', '认证', '找不到']) {
        await expectLater(
          file.download(),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains(message),
            ),
          ),
        );
      }
      expect(calls, 3);
    });

    test('无内容不覆盖已有文件，分块读取超限即停止', () async {
      int calls = 0;
      server.listen((request) async {
        calls++;
        try {
          final block = List.filled(65536, 65);
          for (int i = 0; i <= backupLimit ~/ block.length; i++) {
            request.response.add(block);
          }
          await request.response.close();
        } on IOException {
          // 客户端到达上限后会立即断开。
        }
      });
      await expectLater(
        file.upload(BackupSnapshot.capture({})),
        throwsFormatException,
      );
      expect(calls, 0);
      await expectLater(
        file.download(),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('8 MB'),
          ),
        ),
      );
      expect(calls, 1);
    });
  });
}

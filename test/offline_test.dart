import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/downloads.dart';
import 'package:starveil/library.dart';
import 'package:starveil/playback_options.dart';

Binding line(
  String url, {
  int num = 1,
  String kind = 'regular',
  int season = 1,
}) => Binding({
  ...Binding.fromRule('test', '测试源', {
    'series': 'sea',
    'title': '潮汐',
    'id': '$num',
    'season': season,
    'episode': num,
    'kind': kind,
    'url': 'https://example.org/$num.mp4',
    'comments': [
      [500, '出发'],
    ],
  }).data,
  'url': url,
});
Future<void> settled(DownloadQueue q, DownloadTask t) async {
  final end = DateTime.now().add(const Duration(seconds: 10));
  while (q.busy(t) || t.status == TaskStatus.waiting) {
    if (DateTime.now().isAfter(end)) fail('任务超时 ${t.status}');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test('播放设置按季、分集类型持久化，续播不重复跳片头，短片不跳', () {
    const options = PlaybackOptions(
      intro: 90,
      outro: 80,
      autoplay: true,
      preload: true,
    );
    const regular = Duration(minutes: 24);
    expect(options.opening(Duration.zero, regular).inSeconds, 90);
    expect(options.opening(const Duration(seconds: 13), regular).inSeconds, 13);
    expect(
      options.opening(Duration.zero, const Duration(seconds: 90)),
      Duration.zero,
    );
    expect(options.atCredits(const Duration(seconds: 1359), regular), false);
    expect(options.atCredits(const Duration(seconds: 1360), regular), true);
    expect(options.nearEnd(const Duration(seconds: 1330), regular), true);
    final db = sqlite3.openInMemory();
    final lib = Library(db);
    final group = line('a').group;
    lib.setPlaybackOptions(group, options);
    lib.privacy(true);
    lib.setPlaybackOptions(group, const PlaybackOptions());
    final restored = Library(db);
    expect(restored.playbackOptions[group]!.data, options.data);
    restored.dispose();
  });
  test('下一集必须同组、相邻、可用', () {
    Episode ep(Binding b) => Episode(b, [b]);
    final current = ep(line('a'));
    final others = [
      ep(line('b', num: 2, season: 2)),
      ep(line('s', num: 2, kind: 'special')),
      ep(line('d', num: 3)),
      Episode(line('c', num: 2), []),
    ];
    expect(adjacent(current, others), isNull);
    final right = ep(line('e', num: 2));
    expect(adjacent(current, [...others, right]), right);
  });
  group('前台下载', () {
    late Directory dir;
    late HttpServer server;
    late String base;
    setUp(() async {
      dir = await Directory('build').createTemp('offline-test-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
    });
    tearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    DownloadQueue queue(String address) {
      final db = sqlite3.open('${dir.path}/store.db');
      final q = DownloadQueue(
        db,
        dir,
        (b) async => Binding({...b.data, 'url': address}),
        allowLoopback: true,
      );
      addTearDown(() {
        q.dispose();
        db.close();
      });
      return q;
    }

    test('相同任务去重，队列串行，下载后规则弹幕和外挂字幕可离线使用', () async {
      final requested = <String>[];
      server.listen((req) async {
        requested.add(req.uri.path);
        final res = req.response;
        final data = req.uri.path == '/a.srt'
            ? utf8.encode('1\n00:00:01,000 --> 00:00:02,000\n字幕')
            : List.filled(6000, 15);
        res.headers.contentType=ContentType.binary;
        res.contentLength = data.length;
        res.add(data);
        await res.close();
      });
      final db = sqlite3.openInMemory();
      final lib = Library(db, downloadDir: dir, allowLoopback: true);
      addTearDown(lib.dispose);
      final a = line('$base/a.mp4'), b = line('$base/b.mp4', num: 2);
      a.data['subtitleUrl'] = '$base/a.srt';
      lib.remote[a.key] = a;
      lib.remote[b.key] = b;
      final q = lib.downloads;
      final t = q.add(a);
      expect(q.add(a), same(t));
      lib.setCacheComments(false);
      final t2 = q.add(b);
      expect(t2.line.comments, isEmpty);
      expect(b.comments, isNotEmpty);
      expect(t.line.comments, isNotEmpty);
      expect(t2.status, TaskStatus.waiting);
      await settled(q, t2);
      expect(requested, ['/a.mp4', '/a.srt', '/b.mp4']);
      expect(t.status, TaskStatus.complete);
      expect(t.subtitle, true);
      lib.enable('test', false);
      final offline = lib.episodes(a).first.lines.single;
      expect(offline.offline, true);
      expect(offline.comments.single[1], '出发');
      expect(offline.sameCut(a), true);
      expect(offline.item, a.item);
      expect(
        await File(offline.data['localSubtitle']).readAsString(),
        contains('字幕'),
      );
      expect(
        db.select('SELECT payload FROM downloads').first['payload'],
        isNot(contains('127.0.0.1')),
      );
      lib.record(
        Watch(
          offline.item,
          offline,
          const Duration(seconds: 4),
          const Duration(seconds: 9),
          false,
        ),
      );
      await q.remove(t);
      expect(lib.resume()!.position.inSeconds, 4);
      expect(q.copies.length, 1);
    });
    for (final changed in [false, true]) {
      test('中断后重建队列并校验 If-Range，文件变化=$changed', () async {
        final url = '$base/a.mp4';
        final requests = <String?>[];
        final started = Completer<void>();
        final release = Completer<void>();
        server.listen((req) async {
          final range = req.headers.value('range');
          requests.add(range);
          final res = req.response;
          res.headers.contentType=ContentType.binary;
          res.bufferOutput=false;
          res.headers.set(
            'ETag',
            changed && requests.length > 1 ? '"next"' : '"original"',
          );
          if (requests.length == 1) {
            res.contentLength = 12000;
            res.add(List.filled(4000, 1));
            await res.flush();
            started.complete();
            await release.future;
            try {
              res.add(List.filled(8000, 2));
              await res.close();
            } catch (_) {
              return;
            }
            return;
          }
          expect(req.headers.value('if-range'), '"original"');
          if (!changed) {
            res.statusCode = 206;
            res.headers.set('Content-Range', 'bytes 4000-11999/12000');
          }
          res.contentLength = changed ? 12000 : 8000;
          res.add(List.filled(res.contentLength, 2));
          await res.close();
        });
        final q = queue(url);
        final t = q.add(line(url));
        await started.future.timeout(const Duration(seconds: 3));
        for (int i = 0; i < 100 && t.received == 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(t.received, 4000,reason:t.error);
        q.pause(t);
        release.complete();
        await settled(q, t);
        expect(t.status, TaskStatus.paused);
        final again = queue(url);
        final restored = again.tasks.values.single;
        again.resume(restored);
        await settled(again, restored);
        expect(requests, [null, 'bytes=4000-']);
        expect(restored.status, TaskStatus.complete, reason: restored.error);
        final bytes = await again.file(restored).readAsBytes();
        expect(bytes.length, 12000);
        expect(bytes.first, changed ? 2 : 1);
        expect(bytes.last, 2);
      });
    }
    test('HLS 分片失败保留完成边界，重试只接续未完成分片', () async {
      final urls = <String>[];
      server.listen((req) async {
        final path = req.uri.path;
        urls.add(path);
        final r = req.response;
        if (path.endsWith('.m3u8')) {
          r.write(
            '#EXTM3U\n#EXTINF:2,\na.ts\n#EXTINF:2,\nb.ts\n#EXT-X-ENDLIST\n',
          );
        } else if (path == '/b.ts' && urls.length == 3) {
          r.statusCode = 503;
        } else {
          r.add(List.filled(188, 0x47));
        }
        await r.close();
      });
      final url = '$base/show.m3u8';
      final q = queue(url);
      final t = q.add(line(url));
      await settled(q, t);
      expect(t.status, TaskStatus.failed);
      expect(t.segments, 1);
      q.resume(t);
      await settled(q, t);
      expect(t.status, TaskStatus.complete, reason: t.error);
      expect(await q.file(t).length(), 376);
      expect(urls, ['/show.m3u8', '/a.ts', '/b.ts', '/show.m3u8', '/b.ts']);
    });
    test('不支持的加密 HLS 不产生可播放副本', () async {
      server.listen((req) async {
        req.response.write(
          '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128\n#EXTINF:2,\na.ts\n#EXT-X-ENDLIST',
        );
        await req.response.close();
      });
      final url = '$base/show.m3u8';
      final q = queue(url);
      final t = q.add(line(url));
      await settled(q, t);
      expect(t.status, TaskStatus.failed);
      expect(q.copies, isEmpty);
    });
  });
}

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:media_kit_video/media_kit_video.dart' show Video;
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/downloads.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';
import 'package:starveil/player.dart';

const longSample = String.fromEnvironment('M1_SAMPLE');
const alternate = String.fromEnvironment('M1_ALTERNATE');
const target = Duration(minutes: 8, seconds: 30);
const length = Duration(minutes: 24);

Binding line(String id, {int number = 3, String cut = 'tv', String? url}) {
  final b = Binding.fromRule(id, id, {
    'series': 'test',
    'id': 'ep$number',
    'title': '验收样片',
    'bangumi': 123,
    'episode': number,
    'cut': cut,
    'url': 'https://example.org/unused.mp4',
  });
  return Binding({...b.data, 'url': url ?? File(longSample).uri.toString()});
}

Future<void> waitUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 250 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsOneWidget);
}

Future<int> pause(WidgetTester tester) async {
  await waitUntil(tester, find.byTooltip('暂停'));
  await tester.pump(const Duration(milliseconds: 350));
  await tester.tap(find.byTooltip('暂停'));
  await tester.pump(const Duration(milliseconds: 250));
  final player = tester.widget<Video>(find.byType(Video)).controller.player;
  expect(player.state.playing, isFalse);
  return player.state.position.inMilliseconds;
}

Future<void> tap(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await waitUntil(tester, finder);
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 150));
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> detach(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  late Directory root;

  setUp(() async {
    expect(longSample, isNotEmpty, reason: '请指定 M1_SAMPLE 24 分钟样片');
    expect(await File(longSample).exists(), isTrue);
    root = await File(longSample).parent.createTemp('m1-');
  });

  testWidgets('同一集手动换线、重开片库续播、异版试播与切集隔离', (tester) async {
    final a = line('A'), b = line('B');
    final c = line('C', cut: 'extended', url: File(alternate).uri.toString());
    final other = line('A', number: 4), next = line('B', number: 4);
    expect(await File(alternate).exists(), isTrue);
    final first = await openLibrary(root);
    first.cacheResults([a, b, c, other, next]);
    first.record(Watch(a.item, a, target, length, false));
    await tester.pumpWidget(StarVeil(first));
    await tester.pumpAndSettle();
    final start = Stopwatch()..start();
    await tester.tap(find.text('继续观看'));
    await waitUntil(tester, find.byTooltip('暂停'));
    final readyMs = start.elapsedMilliseconds;
    final firstPos = await pause(tester);
    expect(firstPos, closeTo(target.inMilliseconds, 2000));
    await tap(tester, '线路 · A');
    await tap(tester, 'B');
    final switched = await pause(tester);
    expect(switched, closeTo(firstPos, 2000));
    expect(first.resume()!.line.key, b.key);
    expect(first.preferred[b.group], b.source);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final saved = first.resume()!.position;
    await detach(tester);
    first.dispose();

    final second = await openLibrary(root);
    addTearDown(second.dispose);
    second.cacheResults([a, b, c, other, next]);
    // SQLite 的观看位置按毫秒保存，播放器内部可带有亚毫秒部分。
    expect(second.resume()!.position.inMilliseconds, saved.inMilliseconds);
    await tester.pumpWidget(StarVeil(second));
    await tester.pumpAndSettle();
    await tap(tester, '继续观看');
    final resumed = await pause(tester);
    expect(find.text('线路 · B'), findsOneWidget);
    expect(resumed, closeTo(saved.inMilliseconds, 2000));
    binding.reportData = {
      'readyMs': readyMs,
      'firstDeltaMs': firstPos - target.inMilliseconds,
      'switchDeltaMs': switched - firstPos,
      'resumeDeltaMs': resumed - saved.inMilliseconds,
    };
    await tap(tester, '线路 · B');
    await tap(tester, 'C');
    final beforeTrial = second.resume()!.position;
    await tap(tester, '从头试播');
    expect(await pause(tester), lessThan(3000));
    expect(second.resume()!.position, beforeTrial);
    expect(second.resume()!.line.key, b.key);
    await tap(tester, '返回原版');
    expect(await pause(tester), closeTo(beforeTrial.inMilliseconds, 2000));
    await tap(tester, '下一集');
    await pause(tester);
    expect(find.text('线路 · B'), findsOneWidget);
    expect(second.history[next.item]!.line.key, next.key);
    expect(second.history[b.item]!.position.inMinutes, 8);
    expect(find.text('下一集'), findsNothing);
    await detach(tester);
  });

  testWidgets('回环下载完成后关闭服务、重开片库、无痕播放离线副本', (tester) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final file = File(longSample);
    var requests = 0;
    server.listen((req) async {
      requests++;
      req.response.headers.contentType = ContentType('video', 'mp4');
      req.response.contentLength = await file.length();
      await file.openRead().pipe(req.response);
    });
    final ref = line('A', url: 'http://127.0.0.1:${server.port}/sample.mp4');
    final library = Library(
      sqlite3.open('${root.path}/starveil.db'),
      allowLoopback: true,
      downloadDir: Directory('${root.path}/offline'),
    );
    library.cacheResults([ref]);
    library.favorite(ref);
    library.record(Watch(ref.item, ref, target, length, false));
    try {
      final job = library.downloads.add(ref);
      for (var i = 0; i < 200 && library.downloads.busy(job); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(job.status, TaskStatus.complete);
      expect(job.received, await file.length());
    } finally {
      await server.close(force: true);
      library.dispose();
    }
    expect(requests, 1);
    final offline = await openLibrary(root);
    addTearDown(offline.dispose);
    expect(offline.episodes(ref).single.lines.single.offline, isTrue);
    offline.privacy(true);
    await tester.pumpWidget(StarVeil(offline));
    await tester.pumpAndSettle();
    await tap(tester, '继续观看');
    expect(await pause(tester), closeTo(target.inMilliseconds, 2000));
    expect(find.text('线路 · 离线 · A'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(offline.resume()!.position, target);
    expect(offline.resume()!.line.offline, isFalse);
    expect(offline.favorites, contains(ref.work));
    await detach(tester);
  });

  testWidgets('已看条目从头重看，失效字幕不影响键盘定位与暂停', (tester) async {
    final lib = await openLibrary(root);
    addTearDown(lib.dispose);
    final b = Binding.local(longSample, '重看样片');
    b.data['localSubtitle'] = '${root.path}/missing.srt';
    lib.record(Watch(b.item, b, length, length, true));
    expect(lib.resume(), isNull);
    await tester.pumpWidget(
      MaterialApp(home: PlayerPage(lib, Episode(b, [b]))),
    );
    await waitUntil(tester, find.byTooltip('暂停'));
    await tester.pump(const Duration(milliseconds: 400));
    final player = tester.widget<Video>(find.byType(Video)).controller.player;
    expect(player.state.position.inSeconds, lessThan(3));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    final position = await pause(tester);
    expect(position, closeTo(10000, 2500));
    expect(lib.resume()!.item, b.item);
    expect(lib.resume()!.done, isFalse);
    await detach(tester);
  });

  testWidgets('文件失效时保留进度并提供重选入口', (tester) async {
    final lib = await openLibrary(root);
    addTearDown(lib.dispose);
    final b = Binding.local('${root.path}/unavailable.mp4', '失效样片');
    lib.record(Watch(b.item, b, target, length, false));
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    await tap(tester, '继续观看');
    await waitUntil(tester, find.text('重新选择文件'));
    expect(find.text('重试'), findsOneWidget);
    expect(lib.resume()!.position, target);
    await detach(tester);
  });

  testWidgets('全部线路不可用时原位重试，无误跳集或进度丢失', (tester) async {
    final lib = await openLibrary(root);
    addTearDown(lib.dispose);
    final path = File('${root.path}/missing.mp4');
    final a = line('A', number: 2, url: path.uri.toString());
    final next = line('B', number: 3);
    lib.cacheResults([a, next]);
    lib.record(Watch(a.item, a, target, length, false));
    final episode = lib.episodes(a).first;
    expect(episode.lines.single.key, a.key);
    await tester.pumpWidget(MaterialApp(home: PlayerPage(lib, episode)));
    await waitUntil(tester, find.text('重试'));
    expect(find.textContaining('已保留 08:30'), findsOneWidget);
    expect(find.textContaining('第 2 集'), findsOneWidget);
    expect(lib.history.keys, [a.item]);
    expect(lib.resume()!.position, target);
    await File(longSample).copy(path.path);
    await tap(tester, '重试');
    expect(await pause(tester), closeTo(target.inMilliseconds, 2000));
    expect(lib.resume()!.line.item, a.item);
    await detach(tester);
  });
}

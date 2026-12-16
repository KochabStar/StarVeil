import 'dart:io';

import 'package:material_ui/material_ui.dart' show TextField, TextInputAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/library.dart';
import 'package:starveil/local_videos.dart';
import 'package:starveil/main.dart';
import 'package:starveil/catalog.dart';

void main() {
  test('递归扫描按路径去重，重启与移出不影响观看记录', () async {
    final root = await Directory('build').createTemp('local-video-');
    addTearDown(() => root.delete(recursive: true));
    for (final name in ['潮汐.MP4', '二/潮汐.MP4', '字幕.srt', '片段.mp4.txt']) {
      await File('${root.path}/$name').create(recursive: true);
    }
    final files = await scanVideos(root).toList();
    expect(files, hasLength(2));
    expect(files.every((b) => b.title == '潮汐.MP4'), isTrue);
    final dbPath = '${root.path}/test.db';
    final first = Library(sqlite3.open(dbPath));
    first.addVideos([...files, ...files]);
    final b = files.first;
    first.favorite(b);
    first.record(
      Watch(
        b.item,
        b,
        const Duration(seconds: 10),
        const Duration(minutes: 1),
        false,
      ),
    );
    first.dispose();
    final second = Library(sqlite3.open(dbPath));
    expect(second.videos, hasLength(2));
    expect(second.videos[b.url]!.item, b.item);
    second.removeVideo(b.url);
    second.dispose();
    final third = Library(sqlite3.open(dbPath));
    addTearDown(third.dispose);
    expect(third.videos.keys, [files.last.url]);
    expect(third.resume(b.work)!.position, const Duration(seconds: 10));
    expect(third.favorites, contains(b.work));
    expect(await File(b.url).exists(), isTrue);
  });

  testWidgets('仅搜索本机记录能找到未播放的视频，收藏后结果不重复', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final a = Binding.local('a.mp4', '潮汐A.mp4');
    lib.addVideos([a, Binding.local('b.mp4', '潮汐B.mp4')]);
    lib.favorite(a);
    await tester.pumpWidget(StarVeil(lib));
    await tester.tap(find.text('搜索').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('仅搜索本机记录'));
    await tester.enterText(find.byType(TextField), '潮汐');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('潮汐A.mp4'), findsOneWidget);
    expect(find.text('潮汐B.mp4'), findsOneWidget);
  });

  testWidgets('片库可查看本地视频并独立移出', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    lib.addVideos([Binding.local('one.mp4', 'one.mp4')]);
    await tester.pumpWidget(StarVeil(lib));
    await tester.tap(find.text('片库').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('本地视频'));
    await tester.pumpAndSettle();
    expect(find.text('one.mp4'), findsWidgets);
    await tester.tap(find.byTooltip('移出片库，保留文件'));
    await tester.pumpAndSettle();
    expect(lib.videos, isEmpty);
    expect(find.text('one.mp4'), findsNothing);
  });
}

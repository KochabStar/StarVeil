import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3, SqliteException;
import 'package:starveil/backup.dart';
import 'package:starveil/bangumi.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/danmaku.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';
import 'package:starveil/playback_options.dart';

import 'rules_test.dart' show fixture, results, details;
import 'starveil_test.dart' show source, watch;

Library memoryLibrary() {
  final lib = Library(sqlite3.openInMemory());
  addTearDown(lib.dispose);
  return lib;
}

BackupSnapshot roundTrip(Library lib, {Set<Uri> links = const {}}) =>
    BackupSnapshot.decode(lib.backupStore.capture(publicUrls: links).encode());

void main() {
  test('跨设备恢复收藏、追更、偏好、映射与原集续播，保留本机独有记录和来源', () {
    final a = memoryLibrary(), b = memoryLibrary();
    final train = source('rail');
    final ep = train.items.last;
    final unknown = source('extra', kind: 'unknown', nums: [0]);
    a.install(train);
    a.install(unknown);
    a.favorite(ep);
    a.setFollowing(ep, true);
    a.setNotifications(ep.work, false);
    a.bind(unknown.items.single, ep);
    a.record(watch(ep), remember: true);
    a.setPlaybackOptions(
      ep.group,
      const PlaybackOptions(intro: 80, autoplay: true),
    );
    a.saveCommentStyle(CommentStyle(rows: 8, blocked: '屏蔽'));
    a.matchComments(ep.item, EpisodeMatch(33, '列车', '第三话'));
    final local = Binding.local('local.mp4', '本机');
    b.addVideos([local]);
    b.favorite(local);
    b.record(watch(ep, seconds: 20));
    b.install(train);
    b.install(unknown);
    final snapshot = roundTrip(a);
    final plan = b.backupStore.preview(snapshot);
    expect(plan.added, 7);
    expect(plan.replaced, 1);
    expect(b.resume()!.position.inSeconds, 20);
    expect(b.backupStore.canUndo, isFalse);
    b.backupStore.apply(plan);
    expect(b.favorites.keys, containsAll([local.work, ep.work]));
    expect(b.videos.keys, [local.url]);
    expect(b.sources['rail'], same(train));
    expect(b.follows[ep.work]!.notify, isFalse);
    expect(b.preferred[ep.group], train.id);
    expect(b.playbackOptions[ep.group]!.intro, 80);
    expect(b.commentStyle.blocked, '屏蔽');
    expect(b.commentMatches[ep.item]!.id, 33);
    expect(b.resume()!.position.inMilliseconds, 510000);
    expect(b.episodes(b.resume()!.line).last.lines, hasLength(2));
    expect(b.backupStore.preview(snapshot).hasChanges, isFalse);
    expect(b.backupStore.canUndo, isTrue);
    final undo = b.backupStore.previewUndo();
    expect(undo.removed, 7);
    expect(undo.replaced, 1);
    b.backupStore.apply(undo);
    expect(b.resume()!.position.inSeconds, 20);
    expect(b.favorites.keys, [local.work]);
    expect(b.follows, isEmpty);
    expect(b.links, isEmpty);
    expect(b.commentStyle.blocked, isEmpty);
    expect(b.backupStore.canUndo, isFalse);
  });

  test('导出排除路径、下载标记、播放地址、私密参数及未勾选订阅', () {
    final lib = memoryLibrary();
    final local = Binding.local('D:/private/home.mp4', '本机视频');
    lib.addVideos([local]);
    lib.favorite(local);
    lib.record(watch(local), remember: true);
    lib.setPlaybackOptions(local.group, const PlaybackOptions(intro: 12));
    lib.matchComments(local.item, EpisodeMatch(42, '本机', '样片'));
    final public = Uri.parse('https://example.org/public.json');
    final hidden = Uri.parse('https://example.org/sub?key=hidden');
    final repo = Uri.parse('https://example.org/index.json');
    lib.install(source('a'), subscription: public);
    lib.install(source('b'), subscription: hidden);
    lib.rememberRepository(repo);
    final line = source('a').items.first;
    final copy = Binding({
      ...line.data,
      'key': 'offline:copy',
      'offline': true,
      'originalKey': line.key,
      'url': 'D:/private/copy.mp4',
      'localSubtitle': 'D:/private/copy.srt',
      'ref': 'https://example.org/show?key=hidden',
    });
    lib.record(watch(copy));
    final raw = source('c', bgm: null).data;
    raw['items'][0]['series'] = 'https://example.org/detail?key=hidden';
    lib.favorite(Source.parse(jsonEncode(raw)).items.first);
    final defaultBackup = roundTrip(lib);
    expect(defaultBackup.rows.length, 1);
    final backup = roundTrip(lib, links: {hidden, public, repo});
    expect(backup.rows.length, 3);
    final json = utf8.decode(backup.encode());
    for (final fragment in [
      'private',
      'hidden',
      'offline:',
      '.mp4',
      'localSubtitle',
      'originalKey',
    ]) {
      expect(json, isNot(contains(fragment)));
    }
    final other = memoryLibrary();
    other.backupStore.apply(other.backupStore.preview(backup));
    expect(other.resume()!.line.key, line.key);
    expect(other.resume()!.line.offline, isFalse);
    expect(other.subscriptions, {'a': public});
    expect(other.repositories, {repo});
    expect(other.sources, isEmpty);
    final existing = memoryLibrary();
    existing.install(source('a'), subscription: hidden);
    final preview = existing.backupStore.preview(backup);
    expect(preview.skipped, 1);
    existing.backupStore.apply(preview);
    expect(existing.subscriptions['a'], hidden);
  });

  test('人工关联和资料引用重启后可恢复，撤销不覆盖恢复后的观看进度', () async {
    final a = memoryLibrary();
    final s = fixture('xpath');
    final ref = Subject.parse({'id': 37, 'name': '潮汐列车 第二季'})!.reference;
    a.install(s);
    a.favorite(ref);
    a.setFollowing(ref, true);
    Future<String> read(RuleRequest request) async =>
        request.uri.path == '/search' ? results : details;
    final hit = (await s.lookup('列车', read: read)).first;
    expect(await a.linkSeries(ref, hit, read: read), isTrue);
    final ep = a.episodes(ref).first.info;
    a.record(watch(ep));
    final dir = await Directory('build').createTemp('restore-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/test.db';
    final writer = Library(sqlite3.open(path));
    writer.install(s);
    writer.backupStore.apply(writer.backupStore.preview(roundTrip(a)));
    writer.dispose();
    final b = Library(sqlite3.open(path));
    addTearDown(b.dispose);
    expect(b.favorites[ref.work]!.kind, 'subject');
    expect(b.seriesLinks[hit.key]!['work'], ref.work);
    expect(b.seriesLinks[hit.key]!['displaySeason'], 2);
    expect(b.resume()!.line.label, '第 2 季 · 第 1 集');
    expect(b.followStatuses.single.follow.id, ref.work);
    expect(await b.refresh(b.resume()!.line, read: read), isTrue);
    expect(b.episodes(ref).first.info.displaySeason, 2);
    expect(b.episodes(ref).first.lines, isNotEmpty);
    b.record(watch(ep, seconds: 780));
    final undo = b.backupStore.previewUndo();
    expect(undo.skipped, 1);
    b.backupStore.apply(undo);
    expect(b.resume()!.position.inSeconds, 780);
    expect(b.favorites, isEmpty);
    expect(b.seriesLinks, isEmpty);
  });

  test('拒绝截断、未知版本、校验失败、重复行、路径和不一致的集号', () {
    final a = memoryLibrary();
    a.record(watch(source('a').items.first));
    final bytes = roundTrip(a).encode();
    List<int> altered(void Function(Json) mutate) {
      final root = jsonDecode(utf8.decode(bytes)) as Json;
      root.remove('sha256');
      mutate(root);
      root['sha256'] = sha256.convert(utf8.encode(jsonEncode(root))).toString();
      return utf8.encode(jsonEncode(root));
    }

    for (final bad in [
      bytes.sublist(0, bytes.length - 2),
      utf8.encode(utf8.decode(bytes).replaceFirst('510000', '520000')),
      altered((m) => m['version'] = 99),
      altered((m) => m['records'].add(m['records'].first)),
      altered((m) => m['records'][0][0] = 'source'),
      altered((m) => m['records'][0][2]['line']['url'] = 'D:/local.mp4'),
      altered((m) => m['records'][0][2]['line']['number'] = 7),
      altered((m) => m['records'][0][2]['position'] = -1),
    ]) {
      expect(() => BackupSnapshot.decode(bad), throwsFormatException);
    }
  });

  test('预览过期和事务中途失败都不留下部分修改', () {
    final a = memoryLibrary(), b = memoryLibrary();
    final ep = source('a').items.first;
    a.favorite(ep);
    a.record(watch(ep));
    final backup = roundTrip(a);
    final stale = b.backupStore.preview(backup);
    b.record(watch(ep, seconds: 99));
    expect(() => b.backupStore.apply(stale), throwsFormatException);
    expect(b.favorites, isEmpty);
    expect(b.backupStore.canUndo, isFalse);
    b.db.execute(
      "CREATE TEMP TRIGGER interrupt_test BEFORE UPDATE ON library WHEN NEW.category='watch' BEGIN SELECT RAISE(ABORT, 'test'); END",
    );
    final plan = b.backupStore.preview(backup);
    expect(() => b.backupStore.apply(plan), throwsA(isA<SqliteException>()));
    expect(b.backupStore.canUndo, isFalse);
    expect(b.backupStore.preview(backup).added, 1);
    expect(b.resume()!.position.inSeconds, 99);
  });

  test('第二次恢复后，旧撤销预览失效，不能清除新的恢复点', () {
    final a = memoryLibrary(), b = memoryLibrary();
    final ep = source('a').items.first;
    a.favorite(ep);
    final store = b.backupStore;
    store.apply(store.preview(roundTrip(a)));
    final old = store.previewUndo();
    a.record(watch(ep));
    store.apply(store.preview(roundTrip(a)));
    expect(() => store.apply(old), throwsFormatException);
    expect(b.history, hasLength(1));
    expect(b.favorites, hasLength(1));
    store.apply(store.previewUndo());
    expect(b.history, isEmpty);
    expect(b.favorites, hasLength(1));
  });

  for (final width in [360.0, 1280.0]) {
    testWidgets('备份页先展示范围，取消上传不联网，本机撤销需确认，宽度 $width', (tester) async {
      tester.view.physicalSize = Size(width, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lib = memoryLibrary();
      final other = memoryLibrary();
      other.favorite(source('a').items.first);
      lib.backupStore.apply(lib.backupStore.preview(roundTrip(other)));
      await tester.pumpWidget(StarVeil(lib));
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('来源与设置'));
      await tap(find.text('同步设置'));
      await tap(find.text('WebDAV 备份与恢复'));
      await tester.enterText(
        find.byType(TextField).first,
        'https://example.org/dav/',
      );
      await tap(find.text('上传备份'));
      expect(
        find.text('https://example.org/dav/starveil-v1.json'),
        findsOneWidget,
      );
      await tap(find.text('取消'));
      await tap(find.text('撤销上次恢复'));
      expect(lib.favorites, isNotEmpty);
      await tap(find.text('确认撤销'));
      expect(lib.favorites, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}

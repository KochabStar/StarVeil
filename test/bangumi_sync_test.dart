import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/bangumi.dart';
import 'package:starveil/bangumi_sync.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';

import 'starveil_test.dart' show source, watch;

const show = {'id': 123, 'name': '潮汐列车', 'type': 2};
final ref = Subject.parse(show)!.reference;
const user = {
  'id': 47,
  'username': 'train',
  'nickname': '星星',
  'email': 'user@example.org',
};

Json collection(int type) => {
  'subject_id': 123,
  'subject_type': 2,
  'subject': show,
  'type': type,
  'private': false,
};

Json chapter(
  int id,
  num sort, {
  int status = 0,
  int kind = 0,
  num? ep,
  int subject = 123,
}) => {
  'episode': {
    'id': id,
    'subject_id': subject,
    'type': kind,
    'sort': sort,
    'ep': ep ?? sort,
  },
  'type': status,
};

class FakeAccount {
  int type = 3;
  List<Json> episodes = [];
  int pageSize = 2;
  int? failure;
  int? writeFailure;
  final requests = <Uri>[];
  final writes = <({String method, String path, Json body})>[];

  Future<Object?> request(
    String method,
    Uri uri,
    Json? body,
    String token,
  ) async {
    requests.add(uri);
    expect(uri.origin, 'https://api.bgm.tv');
    expect(uri.toString(), isNot(contains(token)));
    if (failure case final status?) throw BangumiRequestError(status);
    if (method != 'GET') {
      writes.add((method: method, path: uri.path, body: body!));
      if (writeFailure case final status?) throw BangumiRequestError(status);
      return null;
    }
    expect(body, isNull);
    switch (uri.path) {
      case '/v0/me':
        return user;
      case '/v0/users/train/collections':
        expect(uri.queryParameters['subject_type'], '2');
        final offset = int.parse(uri.queryParameters['offset']!);
        return {
          'offset': offset,
          'total': 3,
          'data': offset == 0
              ? [
                  collection(3),
                  {...collection(3), 'subject_type': 1},
                ]
              : [
                  {...collection(3), 'subject_id': 78},
                ],
        };
      case '/v0/users/train/collections/123':
        if (type == 0) throw const BangumiRequestError(404);
        return collection(type);
      case '/v0/users/-/collections/123/episodes':
        expect(uri.queryParameters['episode_type'], '0');
        final offset = int.parse(uri.queryParameters['offset']!);
        return {
          'offset': offset,
          'total': episodes.length,
          'data': episodes.skip(offset).take(pageSize).toList(),
        };
      default:
        fail('非预期接口');
    }
  }

  Library library() {
    final lib = Library(
      sqlite3.openInMemory(),
      accountRequest: request,
      bangumiRequest: (_, _) async => show,
    );
    addTearDown(lib.dispose);
    return lib;
  }
}

void main() {
  test('只在主动连接时验证，分页仅显示匹配的动画，账号信息不进片库和备份', () async {
    final api = FakeAccount();
    final lib = api.library();
    expect(api.requests, isEmpty);
    await expectLater(lib.connectBangumi(' '), throwsFormatException);
    expect(api.requests, isEmpty);
    await lib.connectBangumi('demo-credential');
    final account = lib.account!;
    expect(account.nickname, '星星');
    final page = await account.collections();
    expect(page.entries.single.ref.work, ref.work);
    expect(page.next, 2);
    expect((await account.collections(offset: 2)).entries, isEmpty);
    expect(lib.db.select('SELECT * FROM library'), isEmpty);
    expect(lib.db.select('SELECT * FROM bangumi_cache'), isEmpty);
    lib.favorite(ref);
    final backup = utf8.decode(lib.backupStore.capture().encode());
    expect(backup, isNot(contains('demo-credential')));
    expect(backup, isNot(contains('user@example.org')));
    lib.privacy(true);
    expect(lib.account, isNull);
    await expectLater(
      account.collections(),
      throwsA(isA<BangumiRequestError>()),
    );
    await expectLater(
      lib.connectBangumi('demo-credential'),
      throwsFormatException,
    );
    expect(api.requests, hasLength(3));
  });

  test('认证失败不保存账号，登录期间切入无痕会丢弃迟到的响应', () async {
    final api = FakeAccount()..failure = 401;
    final lib = api.library();
    await expectLater(
      lib.connectBangumi('invalid'),
      throwsA(isA<BangumiRequestError>()),
    );
    expect(lib.account, isNull);
    final pending = Completer<Object?>();
    final second = Library(
      sqlite3.openInMemory(),
      accountRequest: (_, _, _, _) => pending.future,
    );
    addTearDown(second.dispose);
    final connection = second.connectBangumi('demo-credential');
    second.privacy(true);
    second.privacy(false);
    pending.complete(user);
    await connection;
    expect(second.account, isNull);
  });

  test('分页对比按章节 ID 双向补齐，保留 08:30 续播和已关闭的提醒', () async {
    final api = FakeAccount()
      ..episodes = [
        chapter(403, 3, status: 2),
        chapter(402, 2, status: 2),
        chapter(401, 1),
      ];
    final lib = api.library();
    final s = source('a');
    lib.install(s);
    lib.install(source('b'));
    lib.record(watch(s.items.first, done: true));
    lib.record(watch(s.items[1]));
    lib.setFollowing(ref, true);
    lib.setNotifications(ref.work, false);
    await lib.connectBangumi('demo-credential');
    final sync = BangumiSync(lib);
    final plan = await sync.compare(ref);
    expect(plan.uploads.single.chapter, 401);
    expect(plan.downloads.single.chapter, 403);
    expect(plan.skipped['保留本机续播位置'], 1);
    expect(api.writes, isEmpty);
    expect(lib.favorites, isEmpty);
    await sync.apply(plan, upload: false);
    expect(lib.favorites, contains(ref.work));
    expect(lib.follows[ref.work]!.notify, isFalse);
    expect(lib.history[s.items.last.item]!.done, isTrue);
    expect(lib.resume()!.position.inSeconds, 510);
    expect(api.writes, isEmpty);
    final updated = await sync.compare(ref);
    expect(updated.canImport, isFalse);
    await sync.apply(updated, upload: true);
    expect(api.writes.single.method, 'PATCH');
    expect(api.writes.single.path, '/v0/users/-/collections/123/episodes');
    expect(api.writes.single.body, {
      'episode_id': [401],
      'type': 2,
    });
    api.episodes.last['type'] = 2;
    expect((await sync.compare(ref)).change, CloudChange.none);
  });

  test('无来源也能导入在看收藏和追更，不创建虚假进度', () async {
    final api = FakeAccount();
    final lib = api.library();
    await lib.connectBangumi('demo-credential');
    final sync = BangumiSync(lib);
    final plan = await sync.compare(ref);
    expect(plan.addFollow, isTrue);
    await sync.apply(plan, upload: false);
    expect(lib.favorites[ref.work]!.title, ref.title);
    expect(lib.follows, contains(ref.work));
    expect(lib.history, isEmpty);
    expect(api.requests.any((uri) => uri.path.endsWith('/episodes')), isFalse);
    expect(api.writes, isEmpty);
  });

  test('排除重复集号、同 ID 多集、非正片、分数集、跨条目、顺序冲突及抛弃项', () async {
    final api = FakeAccount()
      ..episodes = [
        chapter(51, 1),
        chapter(52, 1),
        chapter(53, 2),
        chapter(53, 3),
        chapter(54, 4, kind: 1),
        chapter(55, 5, ep: 5.5),
        chapter(56, 6, subject: 999),
        chapter(57, 7, ep: 8),
        chapter(58, 8),
        chapter(59, 9, status: 3),
        chapter(60, 10),
      ];
    final lib = api.library();
    final regular = source('a', nums: List.generate(10, (i) => i + 1));
    final sp = source('s', nums: [1], kind: 'special');
    lib.install(regular);
    lib.install(sp);
    for (final b in [...regular.items, ...sp.items]) {
      lib.record(watch(b, done: true));
    }
    await lib.connectBangumi('demo-credential');
    final sync = BangumiSync(lib);
    final plan = await sync.compare(ref);
    expect(plan.uploads.map((e) => e.chapter), [60]);
    expect(plan.skipped['非正片'], 1);
    final next = source('next', nums: [1]).data;
    next['items'].single['season'] = 2;
    lib.install(Source.parse(jsonEncode(next)));
    expect((await sync.compare(ref)).uploads, isEmpty);
    await expectLater(sync.apply(plan, upload: true), throwsFormatException);
    final local = source('no-id', bgm: null).items.first;
    await expectLater(sync.compare(local), throwsFormatException);
    expect(api.writes, isEmpty);
  });

  test('待核对线路和已解除人工关联的进度不上传', () async {
    final api = FakeAccount()..episodes = [chapter(42, 1), chapter(43, 2)];
    final lib = api.library();
    final s = source('a');
    lib.install(s);
    final pending = source('u', kind: 'unknown', nums: [0]).items.single;
    lib.record(
      Watch(s.items.first.item, pending, Duration.zero, Duration.zero, true),
    );
    final previous = Binding({...s.items[1].data, 'manualKey': 'removed'});
    lib.record(watch(previous, done: true));
    await lib.connectBangumi('demo-credential');
    final plan = await BangumiSync(lib).compare(ref);
    expect(plan.skipped['来源关联待核对'], 2);
    expect(plan.uploads, isEmpty);
  });

  test('私密创建和更新收藏分开确认，保留搁置、看过和抛弃状态', () async {
    final api = FakeAccount()..type = 0;
    final lib = api.library();
    lib.favorite(ref);
    await lib.connectBangumi('demo-credential');
    final sync = BangumiSync(lib);
    final plan = await sync.compare(ref);
    expect(plan.change, CloudChange.wish);
    await sync.apply(plan, upload: true);
    expect(api.writes.single.method, 'POST');
    expect(api.writes.single.body, {'type': 1, 'private': true});
    lib.setFollowing(ref, true);
    expect((await sync.compare(ref)).change, CloudChange.watching);
    api.type = 1;
    await sync.apply(await sync.compare(ref), upload: true);
    expect(api.writes.last.method, 'PATCH');
    expect(api.writes.last.body, {'type': 3});
    for (final type in [2, 4, 5]) {
      api.type = type;
      expect((await sync.compare(ref)).change, CloudChange.none);
    }
    expect(api.writes, hasLength(2));
  });

  test('预览后云端、本机或账号变化均阻止旧写入', () async {
    final api = FakeAccount()..episodes = [chapter(401, 1)];
    final lib = api.library();
    final line = source('a').items.first;
    lib.record(watch(line, done: true));
    await lib.connectBangumi('demo-credential');
    final sync = BangumiSync(lib);
    final plan = await sync.compare(ref);
    api.episodes = [chapter(501, 1)];
    await expectLater(sync.apply(plan, upload: true), throwsFormatException);
    api.episodes = [chapter(401, 1)];
    lib.record(watch(line));
    await expectLater(sync.apply(plan, upload: true), throwsFormatException);
    lib.record(watch(line, done: true));
    lib.disconnectBangumi();
    await lib.connectBangumi('another-credential');
    await expectLater(sync.apply(plan, upload: true), throwsFormatException);
    expect(api.writes, isEmpty);
  });

  test('写入失败不重试，保留本机记录，重查云端后可安全跳过已提交的集数', () async {
    final api = FakeAccount()
      ..episodes = [chapter(51, 1)]
      ..writeFailure = 403;
    final lib = api.library();
    final line = source('a').items.first;
    lib.record(watch(line, done: true));
    await lib.connectBangumi('demo-credential');
    final sync = BangumiSync(lib);
    final plan = await sync.compare(ref);
    await expectLater(
      sync.apply(plan, upload: true),
      throwsA(isA<BangumiRequestError>()),
    );
    expect(api.writes, hasLength(1));
    expect(lib.favorites, isEmpty);
    expect(lib.history[line.item]!.position.inSeconds, 510);
    api.episodes = [chapter(51, 1, status: 2)];
    expect((await sync.compare(ref)).uploads, isEmpty);
    expect(api.writes, hasLength(1));
  });

  testWidgets('从详情打开同步，明确确认后才提交具体章节', (tester) async {
    final api = FakeAccount()..episodes = [chapter(4041, 1)];
    final lib = api.library();
    final s = source('a', nums: [1]);
    lib.install(s);
    lib.record(watch(s.items.single, done: true));
    await lib.connectBangumi('demo-credential');
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('潮汐列车'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    Future<void> tap(String text) async {
      final f = find.text(text);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap('潮汐列车');
    await tap('同步 Bangumi 追番进度');
    await tap('潮汐列车');
    expect(find.textContaining('#4041'), findsOneWidget);
    expect(api.writes, isEmpty);
    await tap('确认写入 Bangumi');
    expect(api.writes.single.body, {
      'episode_id': [4041],
      'type': 2,
    });
    expect(lib.favorites, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final width in [360.0, 1280.0]) {
    testWidgets('账号连接、云端预览、取消和确认后导入，宽度 $width', (tester) async {
      tester.view.physicalSize = Size(width, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = FakeAccount()..episodes = [chapter(401, 1, status: 2)];
      final lib = api.library();
      lib.install(source('a', nums: [1]));
      await tester.pumpWidget(StarVeil(lib));
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('来源与设置'));
      await tap(find.text('同步设置'));
      await tap(find.text('Bangumi 账号与同步'));
      expect(api.requests, isEmpty);
      await tester.enterText(find.byType(TextField), 'demo-credential');
      await tap(find.text('验证并连接'));
      expect(find.text('星星'), findsOneWidget);
      await tap(find.text('云端收藏'));
      await tap(find.text('潮汐列车'));
      expect(find.text('同步预览'), findsOneWidget);
      expect(find.textContaining('#401'), findsOneWidget);
      await tap(find.text('取消'));
      expect(lib.history, isEmpty);
      await tap(find.text('潮汐列车'));
      await tap(find.text('确认导入本机'));
      expect(lib.history.values.single.done, isTrue);
      expect(lib.follows, contains(ref.work));
      await tap(find.text('断开账号'));
      expect(lib.account, isNull);
      expect(api.writes, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}

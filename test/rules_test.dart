import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/bangumi.dart';
import 'package:starveil/main.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/selectors.dart';
import 'package:starveil/subscriptions.dart';

const results = '''<article class="work" data-bangumi="37"><h3><a href="/a">潮汐列车</a></h3></article>
<article class="work"><h3><a href="/b">远星</a></h3></article>''';
const details = '''<ul class="episodes first"><li><a href="/1.mp4">第01集</a></li><li><a href="/2.mp4">2</a></li><li><a href="/sp">SP1</a></li></ul>
<ul class="episodes"><li><a href="/1-b.m3u8">第1话</a></li><li><a href="/extra">预告</a></li></ul>''';
const apiSearch =
    '''{"data":{"items":[{"title":"潮汐列车","id":"train","bangumi":37}]}}''';
const apiDetail =
    '''{"slug":"rail","lines":[{"name":"高清","episodes":[{"name":"01","url":"/play/1.mp4"},{"name":"02","url":"/play/2.mp4"}]}]}''';
Source fixture(String name) =>
    Source.parse(File('examples/$name.json').readAsStringSync());

void main() {
  for (final mode in ['xpath', 'css']) {
    test('$mode 选择器按条目取值，分组不串集，播放页支持静态视频', () async {
      final s = fixture(mode);
      final works = await s.lookup(
        '列车 & +',
        read: (request) async {
          expect(request.uri.queryParameters['keyword'], '列车 & +');
          return results;
        },
      );
      expect(works.map((b) => b.title), ['潮汐列车', '远星']);
      expect(works.last.data['ref'], 'https://media.example.org/b');
      final lib = Library(sqlite3.openInMemory());
      addTearDown(lib.dispose);
      lib.install(s);
      lib.remote[works.first.key] = works.first;
      expect(lib.episodes(works.first), isEmpty);
      expect(
        await lib.refresh(
          works.first,
          read: (request) async {
            expect(request.uri.path, '/a');
            return details;
          },
        ),
        true,
      );
      final eps = lib.episodes(works.first);
      expect(eps.length, 3);
      expect(eps.first.lines.length, 2);
      expect(eps[1].lines.length, 1);
      expect(eps.last.info.kind, 'special');
      expect(lib.active.where((b) => b.pending).single.label, '预告');
      expect(
        await s.rule!.resolve(
          eps.first.lines.first,
          (_) => throw StateError('直链不应解析网页'),
        ),
        'https://media.example.org/1.mp4',
      );
      expect(
        await s.rule!.resolve(
          eps.last.info,
          (_) async => '<video><source src="/sp.m3u8"></video>',
        ),
        'https://media.example.org/sp.m3u8',
      );
      await expectLater(
        s.rule!.resolve(eps.last.info, (_) async => '<html></html>'),
        throwsFormatException,
      );
    });
  }
  test('受限 JSONPath 支持引用键、数组与通配符', () {
    final data = {
      'a.b': [
        {'v': 1},
        {'v': 2},
      ],
    };
    expect(JsonPath(r'''$["a.b"][*].v''').select(data), [1, 2]);
    expect(JsonPath(r'''$['a.b'][1].v''').select(data), [2]);
    for (final path in [r'$..items', r'$.a[1:2]', r'$[?(@.v)]']) {
      expect(() => JsonPath(path), throwsFormatException);
    }
  });
  test('API 嵌套线路、模板变量与集数分别从 0 和 1 开始', () async {
    final src = fixture('api');
    final hit = (await src.lookup(
      '潮 汐',
      read: (request) async {
        expect(request.uri.queryParameters['q'], '潮 汐');
        return apiSearch;
      },
    )).single;
    expect(hit.work, 'bgm:37');
    final lines = await src.expand(
      hit,
      read: (request) async {
        expect(request.uri.path, '/api/shows/train');
        return apiDetail;
      },
    );
    expect(lines.last.routeName, contains('高清'));
    expect(lines.last.url, 'https://media.example.org/play/2.mp4');
    final config = src.data['chapterApiConfig'] as Json;
    config['variables'] = {'slug': r'$.slug'};
    config['episodePage'] = {
      'url': '/shows/@slug',
      'query': {'r': '@roadIndex', 'e': '@episodeNumber'},
    };
    final again = Source.parse(jsonEncode(src.data));
    final templated = await again.expand(hit, read: (_) async => apiDetail);
    expect(templated.last.url, 'https://media.example.org/shows/rail?r=0&e=2');
  });
  test('API 搜索 + XPath 详情支持 sourceTemplate', () async {
    final api = fixture('api').data;
    final config = api['searchApiConfig'] as Json;
    config['sourceTemplate'] = 'https://media.example.org/series/@source';
    final s = Source.parse(
      jsonEncode({
        ...fixture('xpath').data,
        'searchMode': 'api',
        'searchApiConfig': config,
      }),
    );
    final hit = (await s.lookup('a', read: (_) async => apiSearch)).single;
    final lanes = await s.expand(
      hit,
      read: (request) async {
        expect(request.uri.path, '/series/train');
        return details;
      },
    );
    expect(lanes.first.work, 'bgm:37');
  });
  test('更新停用的来源不重新启用，回退时恢复订阅地址', () {
    final s = fixture('css');
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final uri = Uri.parse('https://example.org/rules/css.json');
    lib.install(s, subscription: uri);
    lib.enable(s.id, false);
    final next = Source.parse(jsonEncode({...s.data, 'version': '2.0'}));
    lib.install(next);
    expect(lib.disabled, contains(s.id));
    expect(lib.subscriptions, isEmpty);
    lib.rollback(s.id);
    expect(lib.sources[s.id]!.data['version'], '1.0');
    expect(lib.subscriptions[s.id], uri);
    expect(lib.disabled, contains(s.id));
    expect(
      () => Source.parse(jsonEncode({...s.data, 'searchMode': 'invalid'})),
      throwsFormatException,
    );
    expect(lib.sources[s.id]!.data['version'], '1.0');
  });
  test('仓库条目默认相对解析，停用和跨域项不会被安装', () {
    final uri = Uri.parse('https://example.org/rules/index.json');
    final rows = RepositoryRule.parse(uri, [
      {'name': 'alpha', 'version': '1.5'},
      {'name': 'old', 'deprecated': true},
    ]);
    expect(rows.single.uri.toString(), 'https://example.org/rules/alpha.json');
    expect(
      () => RepositoryRule.parse(uri, [
        {'name': 'outside', 'url': 'https://remote.example.org/a.json'},
      ]),
      throwsFormatException,
    );
  });
  test('不支持的配置在安装前明确报错', () {
    final rule = fixture('xpath').data;
    for (final change in [
      {'usePost': true, 'searchURL': '/search/@keyword'},
      {'searchList': '//a['},
      {'chapterMode': 'js'},
      {
        'antiCrawlerConfig': {'enabled': true},
      },
      {'baseURL': 'file:///tmp/demo'},
    ]) {
      expect(
        () => Source.parse(jsonEncode({...rule, ...change})),
        throwsFormatException,
      );
    }
  });
  test('无 ID 的同名结果不唯一时只作候选，确认后加载，解除后不重新绑定', () async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final s = fixture('xpath');
    lib.install(s);
    final ref = Subject.parse({'id': 37, 'name': '潮汐列车'})!.reference;
    final pending = <Binding>[];
    var page = results.replaceFirst('远星', '潮汐列车');
    Future<String> read(RuleRequest request) async =>
        request.uri.path == '/search' ? page : details;
    final initial = await lib.findEpisodes(
      ref,
      read: read,
      onCandidate: pending.add,
    );
    expect(initial.matched, 0);
    expect(pending.length, 2);
    expect(lib.episodes(ref), isEmpty);
    expect(
      await lib.linkSeries(
        ref,
        pending.first,
        read: (_) async => '<div></div>',
      ),
      false,
    );
    expect(lib.seriesLinks, isEmpty);
    expect(await lib.linkSeries(ref, pending.first, read: read), true);
    final confirmed = lib.episodes(ref).first.info;
    expect(confirmed.work, 'bgm:37');
    lib.remote.clear();
    expect((await lib.findEpisodes(ref, read: read)).matched, 5);
    lib.unlinkSeries(pending.first.key);
    page = results;
    expect((await lib.findEpisodes(ref, read: read)).matched, 0);
    expect(lib.episodes(ref), isEmpty);
    expect(await lib.refresh(confirmed, read: read), false);
  });

  test('跨来源注入的详情地址不会被请求', () async {
    final s = fixture('xpath');
    final hit = (await s.lookup(
      'a',
      read: (_) async =>
          results.replaceAll('/a"', 'https://other.example.org/a"'),
    )).first;
    await expectLater(
      s.expand(hit, read: (_) => throw StateError('不应访问未声明的站点')),
      throwsFormatException,
    );
  });

  testWidgets('规则设置页可查看来源、订阅更新与回退入口', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    lib.install(fixture('api'));
    lib.install(
      fixture('api'),
      subscription: Uri.parse('https://example.org/a.json'),
    );
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('来源与设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('规则管理'));
    await tester.pumpAndSettle();
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text('回退版本'), findsOneWidget);
    await tester.tap(find.text('添加订阅或仓库'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).last,
      'http://example.org/list',
    );
    await tester.tap(find.text('读取'));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法导入'), findsOneWidget);
    expect(lib.sources.length, 1);
    expect(tester.takeException(), isNull);
  });
  test('加载期间停用来源会丢弃迟到的分集', () async {
    final s = fixture('api');
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    lib.install(s);
    final hit = (await s.lookup('a', read: (_) async => apiSearch)).single;
    final pending = Completer<String>();
    final req = lib.refresh(hit, read: (_) => pending.future);
    lib.enable(s.id, false);
    pending.complete(apiDetail);
    expect(await req, false);
    expect(lib.remote, isEmpty);
  });
}

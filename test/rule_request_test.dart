import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/rule_debug.dart';

import 'rules_test.dart' show fixture, apiSearch, results;

const episodes =
    '{"lines":[{"name":"A","episodes":[{"name":"01","url":"/watch/1"}]}]}';

final page = Binding({
  'url': 'https://media.example.org/watch/1',
  'ref': 'series 1',
});
const pageSamples = {
  RuleStep.search: results,
  RuleStep.chapters:
      '<ul class="episodes"><li><a href="/watch/1">第01集</a></li></ul>',
  RuleStep.resolve: '{"data":{"stream":"/stream.m3u8?sample=private"}}',
};
const player = '<div id="player" data-api="/api/play/1"></div>';

void main() {
  test('旧版 usePost 将查询参数移动到表单并保留重复字段和特殊字符', () async {
    final s = Source.parse(
      jsonEncode({
        ...fixture('xpath').data,
        'usePost': true,
        'searchURL': '/search?q=@keyword&tag=1&tag=2',
      }),
    );
    const keyword = '潮 & 雨 + 50%';
    await s.lookup(
      keyword,
      read: (req) async {
        expect(req.method, 'POST');
        expect(req.uri.toString(), 'https://media.example.org/search');
        expect(
          req.headers['content-type'],
          startsWith('application/x-www-form-urlencoded'),
        );
        expect(Uri(query: req.body).queryParametersAll, {
          'q': [keyword],
          'tag': ['1', '2'],
        });
        return results;
      },
    );
  });

  test('嵌套 JSON 保留数字、布尔和数组，表单与查询参数展开重复项', () {
    final data = fixture('play-api').data;
    final Json search = data['searchApiConfig']['request'];
    search['url'] = '/s?lang=zh&lang=en';
    search['query'] = {
      'q': '@keyword',
      'flags': [1, 2],
    };
    search['headers'] = {
      'Content-Type': 'application/json; charset=UTF-8',
      'Accept-Language': 'zh-CN',
    };
    search['body'] = {
      'tags': [
        true,
        null,
        3,
        {'q': '【@keyword】'},
      ],
    };
    data['chapterApiConfig']['request']['body'] = {
      'series': '@source',
      'tags': ['a', 'b'],
    };
    final rule = Source.parse(jsonEncode(data)).rule!;
    final req = rule.prepareSearch('空 & 格');
    expect(req.headers['accept-language'], 'zh-CN');
    expect(req.uri.queryParametersAll, {
      'q': ['空 & 格'],
      'lang': ['zh', 'en'],
      'flags': ['1', '2'],
    });
    expect(jsonDecode(req.body!), {
      'tags': [
        true,
        null,
        3,
        {'q': '【空 & 格】'},
      ],
    });
    expect(Uri(query: rule.prepareChapters('a+b').body).queryParametersAll, {
      'series': ['a+b'],
      'tags': ['a', 'b'],
    });
  });

  test('不支持的请求、无效变量或播放字段在安装前失败', () {
    final data = fixture('play-api').data;
    final Json config = data['searchApiConfig'];
    final Json original = config['request'];
    for (final change in [
      {'method': 'DELETE'},
      {'method': 'GET'},
      {'bodyType': 'none'},
      {
        'bodyType': 'form',
        'body': {
          'q': {'key': '@keyword'},
        },
      },
      {'bodyType': 'xml'},
      {
        'body': {'q': '@invalid'},
      },
      {
        'body': {'q': 'fixed'},
      },
      {'url': 'https://@keyword.example.org/'},
      {
        'headers': {'Cookie': 'abc'},
      },
      {
        'headers': {'Authorization': 'abc'},
      },
      {
        'headers': {'Content-Type': 'text/plain'},
      },
      {
        'headers': {'Accept': 'a\r\nb'},
      },
      {
        'headers': {'Accept': 'a', 'accept': 'b'},
      },
      {
        'headers': {'User-Agent': '@keyword'},
      },
    ]) {
      config['request'] = {...original, ...change};
      expect(
        () => Source.parse(jsonEncode(data)),
        throwsFormatException,
        reason: change.keys.join(','),
      );
    }
    config['request'] = original;
    for (final change in [
      {'directMedia': true},
      {
        'playApiConfig': {'urlPath': r'$..value'},
      },
      {
        'playApiConfig': {
          'request': {'url': 'https://@source.example.org/'},
          'urlPath': r'$.media',
        },
      },
      {'playSelector': '#player'},
      {'playAttribute': 'onclick'},
      {'playJsonPath': r'$.video'},
    ]) {
      expect(
        () => Source.parse(jsonEncode({...data, ...change})),
        throwsFormatException,
      );
    }
  });

  test('静态标签优先，延迟加载的 data-src 和内嵌 JSON 赋值不需要执行脚本', () async {
    final rule = fixture('xpath').rule!;
    expect(
      await rule.resolve(
        page,
        (_) async => '<video src="" data-src="/delayed.mp4"></video>',
      ),
      'https://media.example.org/delayed.mp4',
    );
    expect(
      await rule.resolve(
        page,
        (_) async =>
            '<video data-src="/delayed.mp4"><source src="/first.mp4"></video>',
      ),
      'https://media.example.org/first.mp4',
    );
    final json = Source.parse(
      jsonEncode({
        ...fixture('xpath').data,
        'playSelector': 'script#player',
        'playJsonPath': r'$.url',
      }),
    ).rule!;
    for (final prefix in [
      'window.player',
      'const player',
      'var player',
      'let player',
    ]) {
      expect(
        await json.resolve(
          page,
          (_) async =>
              '<script id="player">$prefix = {"url":"../main.m3u8"};</script>',
        ),
        'https://media.example.org/main.m3u8',
      );
    }
    await expectLater(
      json.resolve(
        page,
        (_) async => '<script id="player">var player = {"url":"/bad.mp4"}; start();</script>',
      ),
      throwsFormatException,
    );
  });

  test('按播放页动态请求同源接口，使用接口地址解析相对路径，直链不再发请求', () async {
    final rule = fixture('play-page').rule!;
    final paths = <String>[];
    final result = await rule.resolve(page, (request) async {
      expect(request.method, 'GET');
      paths.add(request.uri.path);
      return paths.length == 1 ? player : '{"data":{"stream":"main.m3u8"}}';
    });
    expect(paths, ['/watch/1', '/api/play/1']);
    expect(result, 'https://media.example.org/api/play/main.m3u8');
    final direct = Binding({'url': 'https://cdn.example.org/media.MP4?q=1'});
    expect(
      await rule.resolve(direct, (_) async => fail('直链无需额外请求')),
      direct.url,
    );
    for (final bad in [
      'https://other.example.org/api',
      'http://media.example.org/api',
      '/watch/1#same',
      'file:///video',
      'https://a:b@media.example.org/api',
    ]) {
      var calls = 0;
      await expectLater(
        rule.resolve(page, (_) async {
          calls++;
          return '<div id="player" data-api="$bad"></div>';
        }),
        throwsFormatException,
      );
      expect(calls, 1);
    }
  });

  test('播放 API 也可以用 POST，非 HTTPS、无匹配和坏数据不可交给播放器', () async {
    final data = fixture('play-api').data;
    data['playApiConfig']['request'] = {
      'method': 'POST',
      'url': '/resolve',
      'bodyType': 'json',
      'body': {'url': '@episodeUrl', 'id': '@source'},
    };
    final rule = Source.parse(jsonEncode(data)).rule!;
    expect(
      await rule.resolve(page, (r) async {
        expect(r.method, 'POST');
        expect(jsonDecode(r.body!), {'url': page.url, 'id': 'series 1'});
        return '{"data":{"stream":"//cdn.example.org/v.mp4"}}';
      }),
      'https://cdn.example.org/v.mp4',
    );
    for (final bad in [
      '{',
      '{}',
      '{"data":{"stream":12}}',
      '{"data":{"stream":"http://example.org/v.mp4"}}',
    ]) {
      await expectLater(
        rule.resolve(page, (_) async => bad),
        throwsFormatException,
      );
    }
  });

  test('播放页与接口可分别离线调试，临时编辑仅改变匹配结果', () async {
    final s = fixture('play-page');
    final d = RuleDebugger.offline(s);
    addTearDown(d.dispose);
    await d.run(
      RuleStep.search,
      throughResolve: true,
      samples: pageSamples,
      playPageSample: player,
    );
    expect(d.results[RuleStep.resolve]?.matches, {
      'playSelector': 1,
      'urlPath': 1,
    });
    d.trySelectors(RuleStep.resolve, {'urlPath': r'$.missing'});
    await d.run(RuleStep.resolve, samples: pageSamples, playPageSample: player);
    expect(d.results[RuleStep.resolve]?.state, CheckState.failed);
    expect(d.results[RuleStep.resolve]?.matches['urlPath'], 0);
    expect(s.rule!.playApi!['urlPath'], r'$.data.stream');
    expect(d.mediaHost, isNull);
    expect(d.results[RuleStep.resolve]?.message, isNot(contains('private')));
  });

  test('停止检测后不会继续请求页面中的接口', () async {
    final pending = Completer<String>(), started = Completer<void>();
    final paths = <String>[];
    final d = RuleDebugger.online(
      fixture('play-page'),
      allowed: () => true,
      record: (_, _) => fail('已停止'),
      read: (request) async {
        paths.add(request.uri.path);
        if (paths.length == 1) return results;
        if (paths.length == 2) return pageSamples[RuleStep.chapters]!;
        started.complete();
        return pending.future;
      },
    );
    addTearDown(d.dispose);
    final future = d.run(RuleStep.search, keyword: '样本', throughResolve: true);
    await started.future;
    d.reset(RuleStep.resolve);
    pending.complete(player);
    await future;
    expect(paths, ['/search', '/a', '/watch/1']);
    expect(d.results.containsKey(RuleStep.resolve), isFalse);
    expect(d.mediaHost, isNull);
  });

  test('离线调试可走完 JSON 搜索、表单选集和播放接口', () async {
    final source = fixture('play-api');
    expect(source.domains, contains('https://player.example.org'));
    final debug = RuleDebugger.offline(source);
    addTearDown(debug.dispose);
    await debug.run(
      RuleStep.search,
      throughResolve: true,
      samples: const {
        RuleStep.search: apiSearch,
        RuleStep.chapters: episodes,
        RuleStep.resolve: '{"data":{"stream":"/stream.m3u8?sample=private"}}',
      },
    );
    expect(debug.results[RuleStep.resolve]?.state, CheckState.passed);
    expect(debug.results[RuleStep.resolve]?.matches['urlPath'], 1);
    expect(
      debug.results[RuleStep.resolve]?.message,
      isNot(contains('private')),
    );
    expect(debug.ready(RuleStep.media), isFalse);
  });

  test('播放页内嵌 JSON 选择指定播放器，跳过无关视频', () async {
    final source = Source.parse(
      jsonEncode({
        ...fixture('css').data,
        'playSelector': 'script#player',
        'playJsonPath': r'$.streams[0].src',
      }),
    );
    final hit = (await source.lookup('样本', read: (_) async => results)).first;
    final line = (await source.expand(
      hit,
      read: (_) async =>
          '<ul class="episodes"><li><a href="/watch/1">01</a></li></ul>',
    )).single;
    expect(
      await source.rule!.resolve(
        line,
        (_) async => '<video src="/teaser.mp4"></video><script id="player" type="application/json">{"streams":[{"src":"./main.m3u8"}]}</script>',
      ),
      'https://media.example.org/watch/main.m3u8',
    );
  });
}

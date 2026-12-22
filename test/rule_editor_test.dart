import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart' show previewRuleFile;
import 'package:starveil/rule_draft.dart';
import 'package:starveil/rule_editor.dart';
import 'package:starveil/subscriptions.dart';
import 'package:starveil/theme.dart';

import 'rules_test.dart' show fixture;

Future<void> tap(WidgetTester tester, String text) async {
  await tester.pumpAndSettle();
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> open(WidgetTester tester, Library lib, {Source? initial}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: appTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => RuleEditor(
                  initial: initial,
                  library: lib,
                  preview: (c, s) => previewSource(c, lib, s),
                ),
              ),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tap(tester, '打开');
}

Finder field(String name) => find.byKey(ValueKey(name));

String raw(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

void main() {
  testWidgets('批量规则包支持一键导入全部，取消不写入，确认后一次性安装并提示替换订阅', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final a = fixture('css'), b = fixture('xpath');
    final subUrl = Uri.parse('https://example.org/css.json');
    lib.install(a, subscription: subUrl);
    final updatedA = {...a.data, 'version': '2.0'};
    final rawText = jsonEncode([updatedA, b.data]);

    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => previewRuleFile(c, lib, rawText),
              child: const Text('导入'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, '导入');
    expect(find.text('一键导入全部'), findsOneWidget);
    await tap(tester, '一键导入全部');
    expect(find.text('一键导入 2 条规则？'), findsOneWidget);
    expect(find.textContaining('新增 1 条 · 替换 1 条'), findsOneWidget);
    expect(find.textContaining('本地替换会解除对应来源的订阅'), findsOneWidget);
    await tap(tester, '取消');
    expect(lib.sources.keys, [a.id]);
    expect(lib.sources[a.id]!.data['version'], a.data['version']);

    await tap(tester, '一键导入全部');
    await tap(tester, '确认导入全部');
    expect(lib.sources.keys, containsAll([a.id, b.id]));
    expect(lib.sources[a.id]!.data['version'], '2.0');
    expect(lib.subscriptions.containsKey(a.id), isFalse);
    expect(find.textContaining('已确认 2 / 2'), findsOneWidget);
    expect(find.text('一键导入全部'), findsNothing);
  });

  testWidgets('文件导入可直接预览规则包，确认前不写入，返回编辑保留规则', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final a = fixture('css'), b = fixture('xpath');
    final rawText = jsonEncode([
      {...a.data, 'preferSitePlayer': true},
      b.data,
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => previewRuleFile(c, lib, rawText),
              child: const Text('导入'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, '导入');
    expect(lib.sources, isEmpty);
    expect(find.textContaining('已确认 0 / 2'), findsOneWidget);
    await tap(tester, a.name);
    expect(find.textContaining('使用内置播放器'), findsOneWidget);
    await tap(tester, '确认添加');
    expect(lib.sources.keys, [a.id]);
    await tap(tester, '返回编辑');
    expect(jsonDecode(raw(tester)), jsonDecode(rawText));
  });

  for (final file in [
    'source',
    'api',
    'xpath',
    'css',
    'play-api',
    'play-page',
  ]) {
    test('$file 表单保留未编辑字段、扩展和原始类型', () {
      final source = fixture(file);
      final data = {
        ...source.data,
        'extension': {
          'array': [2, false, null],
        },
      };
      final draft = RuleDraft(data);
      expect(draft.build(), data);
      draft.set('name', '新名称');
      final copy = Source.parse(jsonEncode(draft.build()));
      expect(copy.data, {...data, 'name': '新名称'});
      expect(data['name'], source.name);
    });
  }

  test('API 保留嵌套配置，切换请求方式与播放模式只提交当前使用的参数', () {
    final source = fixture('play-api');
    final draft = RuleDraft(source.data)
      ..set('searchApiConfig.request.body', '{')
      ..set('season', '2');
    expect(draft.build, throwsFormatException);
    draft.set(
      'searchApiConfig.request.body',
      r'{"title":"@keyword","counts":[1,2]}',
    );
    final rule = Source.parse(jsonEncode(draft.build())).rule!;
    expect(rule.prepareSearch('潮汐').body, '{"title":"潮汐","counts":[1,2]}');
    expect(rule.data['season'], 2);
    expect(rule.searchConfig['request']['headers'], {
      'Accept': 'application/json',
    });
    draft
      ..set('searchApiConfig.request.method', 'GET')
      ..set('searchApiConfig.request.query', r'{"q":"@keyword"}')
      ..set('@playback', 'direct');
    final getRule = Source.parse(jsonEncode(draft.build())).rule!;
    expect(getRule.prepareSearch('潮').body, isNull);
    expect(getRule.prepareSearch('潮').uri.queryParameters['q'], '潮');
    expect(getRule.playApi, isNull);
    expect(getRule.data['directMedia'], isTrue);
    expect(source.rule!.prepareSearch('潮').method, 'POST');
    draft.set('@playback', 'api');
    expect(draft.build()['playApiConfig'], source.data['playApiConfig']);
  });

  test('分隔选集与两步接口可切换，必填配置错误不会降级到默认播放方式', () {
    final draft = RuleDraft(fixture('api').data)
      ..set('chapterApiConfig.format', 'delimited')
      ..set('chapterApiConfig.roadEpisodesPath', r'$.episodes')
      ..set('@playback', 'pageApi');
    expect(draft.build, throwsFormatException);
    draft
      ..set('playSelector', '#player')
      ..set('playAttribute', 'data-api')
      ..set('playApiConfig.urlPath', r'$.video');
    final rule = Source.parse(jsonEncode(draft.build())).rule!;
    expect(rule.pageBeforeApi, isTrue);
    expect(rule.delimited, isTrue);
    draft.set('@playback', 'api');
    expect(draft.build, throwsFormatException);
    draft.set('playApiConfig.request.url', '/play?page=@episodeUrl');
    expect(
      Source.parse(jsonEncode(draft.build())).rule!.pageBeforeApi,
      isFalse,
    );
  });

  test('分享检查嵌套参数、编码参数和内网地址，只返回风险类别', () {
    expect(ruleShareWarnings(fixture('play-api').data), isEmpty);
    expect(
      ruleShareWarnings({'url': '/api?access%5Ftoken=sample'}),
      contains('凭据或签名参数'),
    );
    expect(
      ruleShareWarnings({
        'query': {'Api-Key': 'sample'},
      }),
      contains('凭据或签名参数'),
    );
    expect(
      ruleShareWarnings({
        'items': [
          {'url': 'https://192.168.1.10/a?sig=sample'},
        ],
      }),
      {'本机或内网地址', '凭据或签名参数'},
    );
  });

  testWidgets('小屏切换分区和 JSON，错误保留草稿，修复后校验预览', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await open(tester, lib);
    await tap(tester, '表单');
    await tap(tester, '播放接口示例');
    await tester.enterText(field('name'), '小屏规则');
    await tap(tester, '搜索');
    final body = field('searchApiConfig.request.body');
    await tester.ensureVisible(body);
    await tester.enterText(body, '{');
    await tap(tester, '详情');
    await tap(tester, 'JSON');
    expect(
      find.textContaining('请检查 searchApiConfig.request.body'),
      findsOneWidget,
    );
    await tap(tester, '搜索');
    expect(tester.widget<TextFormField>(body).initialValue, '{');
    await tester.ensureVisible(body);
    await tester.enterText(body, '{"text":"@keyword"}');
    await tap(tester, 'JSON');
    final data = jsonDecode(raw(tester)) as Json;
    expect(data['name'], '小屏规则');
    expect(data['searchApiConfig']['request']['body'], {'text': '@keyword'});
    data['custom'] = 17;
    await tester.enterText(find.byType(TextField), jsonEncode(data));
    await tap(tester, '表单');
    await tap(tester, '校验并预览');
    await tap(tester, '确认添加');
    expect(lib.sources.values.single.data['custom'], 17);
  });

  testWidgets('批量与非法 JSON 仍能原样修改，单条分享链接可转表单', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await open(tester, lib);
    final source = fixture('css');
    for (final text in [
      '{',
      jsonEncode([source.data, fixture('api').data]),
    ]) {
      await tester.enterText(find.byType(TextField), text);
      await tap(tester, '表单');
      expect(raw(tester), text);
    }
    final link =
        'kazumi://${base64Encode(utf8.encode(jsonEncode(source.data)))}';
    await tester.enterText(find.byType(TextField), link);
    await tap(tester, '表单');
    expect(
      tester.widget<TextFormField>(field('name')).initialValue,
      source.name,
    );
    await tap(tester, 'JSON');
    expect(raw(tester), link);
  });

  testWidgets('离线试调带回选择器，副本拒绝重名并保留原订阅', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final source = fixture('css');
    final url = Uri.parse('https://example.org/css.json');
    lib.install(source, subscription: url);
    await open(tester, lib, initial: source);
    await tap(tester, '离线试调');
    await tap(tester, '载入示例');
    await tester.tap(find.byTooltip('试调搜索选择器'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'article');
    await tap(tester, '临时应用');
    expect(find.textContaining('1 部作品'), findsOneWidget);
    await tap(tester, '运行三步');
    expect(find.textContaining('1 部作品'), findsOneWidget);
    await tap(tester, '带回编辑器');
    await tap(tester, '另存为');
    await tester.enterText(find.byType(TextFormField), source.name);
    await tap(tester, '预览副本');
    expect(find.text('请使用新的来源名称'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '副本');
    await tap(tester, '预览副本');
    expect(lib.sources, hasLength(1));
    await tap(tester, '确认添加');
    expect(lib.sources, hasLength(2));
    expect(lib.subscriptions[source.id], url);
    expect(source.data['searchList'], 'article.work');
    expect(lib.sources.values.last.data['searchList'], 'article');
  });

  testWidgets('原生另存检查 ID、取消不安装，分享提醒不暴露参数值', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final source = Source.parse(
      jsonEncode({
        ...fixture('source').data,
        'extra': {'password': 'demo-value'},
      }),
    );
    lib.install(source);
    await open(tester, lib, initial: source);
    await tester.tap(find.byTooltip('复制已安装规则'));
    await tester.pumpAndSettle();
    expect(find.textContaining('凭据或签名参数'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('demo-value'),
      ),
      findsNothing,
    );
    await tap(tester, '取消');
    await tap(tester, '另存为');
    await tester.enterText(find.byType(TextFormField).last, source.id);
    await tap(tester, '预览副本');
    expect(find.text('请使用新的来源 ID'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).last, 'copy');
    await tap(tester, '预览副本');
    await tap(tester, '取消');
    expect(lib.sources.keys, [source.id]);
  });

  testWidgets('在线试调打开时不自动请求，停用后中断，不修改健康记录', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final source = fixture('xpath');
    lib.install(source);
    await open(tester, lib, initial: source);
    await tap(tester, '在线试调');
    expect(find.textContaining('请核对请求域名'), findsOneWidget);
    expect(find.textContaining('正在检测'), findsNothing);
    lib.enable(source.id, false);
    await tester.pumpAndSettle();
    expect(find.textContaining('来源或设置已变更'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, '在线试调');
    expect(find.textContaining('来源已停用'), findsOneWidget);
    expect(lib.health, isEmpty);
  });
}

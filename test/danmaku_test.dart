import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/comment_panel.dart';
import 'package:starveil/danmaku.dart';
import 'package:starveil/danmaku_overlay.dart';
import 'package:starveil/library.dart';

void main() {
  final sample = parseCommentFile(
    File('examples/comments.json').readAsStringSync(),
  );
  test('旧规则、带模式的 JSON 与 XML 弹幕可共存', () {
    expect(sample.length, 7);
    expect(sample[1].mode, CommentMode.top);
    expect(sample[2].mode, CommentMode.bottom);
    expect(sample[3].mode, CommentMode.scroll);
    final xml = parseCommentFile(
      '<i><d p="3.125,5,25,34816,0,0,0,0">海 &amp; 风</d><d p="1,4,24,255,0">底部</d></i>',
    );
    expect(xml.last.ms, 3125);
    expect(xml.last.rgb, 34816);
    expect(xml.last.text, '海 & 风');
    expect(xml.first.mode, CommentMode.bottom);
    final json = parseCommentFile(
      '{"comments":[{"p":"2.5,1,66051,user","m":"一条"}]}',
    );
    expect(json.single.ms, 2500);
    expect(json.single.rgb, 66051);
    expect(() => parseCommentFile('[[-1,"无效"]]'), throwsFormatException);
    expect(
      () => parseCommentFile('<!DOCTYPE test><i/>'),
      throwsFormatException,
    );
  });
  test('同屏上限、轨道方向、过滤及前后跳转一致', () {
    final schedule = CommentSchedule(sample, 5, CommentStyle(rows: 3));
    final at = schedule.at(3000).toList();
    expect(at.length, 3);
    expect(at.map((e) => e.row).toSet().length, 3);
    expect(at.last.row, 4);
    expect(schedule.at(17000), isEmpty);
    expect(schedule.at(3000).toList(), at);
    final filtered = CommentSchedule(
      sample,
      6,
      CommentStyle(
        blocked: '顶，海边\n对齐',
        modes: {CommentMode.scroll, CommentMode.top},
        speed: 2,
      ),
    );
    expect(filtered.entries.length, 1);
    expect(filtered.entries.first.duration, 3500);
    expect(filtered.at(299), isEmpty);
    expect(filtered.at(300).single.progress(2050), .5);
    expect(filtered.at(3800), isEmpty);
  });
  test('规则扩展支持可选位置与颜色，拒绝无效位置', () {
    final row = {
      'id': 'b',
      'title': '作品',
      'series': 'one',
      'url': 'https://example.org/1.mp4',
      'episode': 1,
      'comments': [
        [0, '示例', 'bottom', 0xff00ff],
      ],
    };
    expect(Binding.fromRule('s', '示例源', row).comments.length, 1);
    expect(
      () => Binding.fromRule('s', '示例源', {
        ...row,
        'comments': [
          [0, '示例', 'bad'],
        ],
      }),
      throwsFormatException,
    );
  });
  test('在线搜索及单集加载按需触发，缓存与无痕隔离', () async {
    final requests = <Uri>[];
    final client = DandanClient(
      'test-app',
      'fixture-only',
      request: (uri, headers) async {
        requests.add(uri);
        expect(uri.host, 'api.dandanplay.net');
        expect(headers['X-AppId'], 'test-app');
        expect(headers['X-Signature'], isNotEmpty);
        expect(headers.containsKey('X-AppSecret'), false);
        if (uri.path.endsWith('episodes')) {
          expect(uri.queryParameters['anime'], '列车 & 春');
          return {
            'animes': [
              {
                'animeTitle': '列车',
                'episodes': [
                  {'episodeId': 8123456789, 'episodeTitle': '第 1 集'},
                ],
              },
            ],
          };
        }
        expect(uri.path, '/api/v2/comment/8123456789');
        expect(uri.queryParameters['withRelated'], 'true');
        return {
          'comments': [
            {'p': '1,4,65535,u', 'm': '测试'},
          ],
        };
      },
    );
    expect(await client.search(''), isEmpty);
    expect(requests, isEmpty);
    final match = (await client.search('列车 & 春')).single;
    await client.search('列车 & 春');
    expect(requests.length, 1);
    expect((await client.comments(match.id)).single.mode, CommentMode.bottom);
    await client.comments(match.id);
    expect(requests.length, 2);
    await client.comments(match.id, cache: false);
    expect(requests.length, 3);
  });
  test('保存偏好与分集匹配，无痕不改写，解除仅影响当前集', () {
    final db = sqlite3.openInMemory();
    final lib = Library(db);
    lib.saveCommentStyle(
      CommentStyle(
        rows: 4,
        speed: 1.25,
        blocked: '预告',
        modes: {CommentMode.top},
      ),
    );
    lib.matchComments('ep1', const EpisodeMatch(23, '列车', '1'));
    lib.privacy(true);
    lib.matchComments('ep1', null);
    lib.matchComments('ep2', const EpisodeMatch(24, '列车', '2'));
    lib.saveCommentStyle(CommentStyle());
    final restored = Library(db);
    expect(restored.commentStyle.rows, 4);
    expect(restored.commentStyle.modes, {CommentMode.top});
    expect(restored.commentStyle.blocked, '预告');
    expect(restored.commentMatches.keys, ['ep1']);
    expect(restored.commentMatches['ep1']!.id, 23);
    restored.matchComments('ep1', null);
    expect(restored.commentMatches, isEmpty);
    restored.dispose();
  });
  testWidgets('弹幕暂停后停止补间，拖动与调整速度不影响界面生命周期', (tester) async {
    final style = CommentStyle();
    Widget overlay(int ms, bool playing) => MaterialApp(
      home: DanmakuOverlay(
        comments: sample,
        style: style,
        time: ms,
        playing: playing,
        rate: 1.5,
      ),
    );
    await tester.pumpWidget(overlay(1000, true));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(overlay(5800, false));
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, false);
    await tester.pumpWidget(overlay(300, true));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
  testWidgets('选择节目后才请求弹幕，应用时带回正确的节目编号', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final calls = <String>[];
    lib.dandan = DandanClient(
      'fixture',
      'test-only',
      request: (uri, _) async {
        calls.add(uri.path);
        if (uri.path.endsWith('episodes')) {
          return {
            'animes': [
              {
                'animeTitle': '测试列车',
                'episodes': [
                  {'episodeId': 87, 'episodeTitle': '第 3 集'},
                ],
              },
            ],
          };
        }
        return {
          'comments': [
            {'p': '2,5,16777215,u', 'm': '出发'},
          ],
        };
      },
    );
    final b = Binding.local('sample.mp4', '不应自动提交的文件名');
    CommentSelection? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDialog<CommentSelection>(
                  context: context,
                  builder: (_) => CommentPanel(
                    lib,
                    Episode(b, [b]),
                    CommentSelection(CommentStyle()),
                    embedded: 0,
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('来源与匹配'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    await tester.enterText(find.byType(TextField), '测试列车');
    await tester.tap(find.byTooltip('搜索节目'));
    await tester.pumpAndSettle();
    expect(calls, ['/api/v2/search/episodes']);
    await tester.ensureVisible(find.text('第 3 集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 3 集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(calls.last, '/api/v2/comment/87');
    expect(result!.match!.id, 87);
    expect(result!.extra.single.mode, CommentMode.top);
    expect(tester.takeException(), isNull);
  });
  for (final w in [360.0, 1280.0]) {
    testWidgets('弹幕面板在 $w 宽度可切换并取消设置', (tester) async {
      tester.view.physicalSize = Size(w, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lib = Library(sqlite3.openInMemory());
      addTearDown(lib.dispose);
      final b = Binding.local('example.mp4', '测试');
      final selection = CommentSelection(CommentStyle());
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<CommentSelection>(
                  context: context,
                  builder: (_) => CommentPanel(
                    lib,
                    Episode(b, [b]),
                    selection,
                    embedded: 3,
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      final topChip = find.widgetWithText(FilterChip, '顶部');
      await tester.tap(topChip);
      await tester.pumpAndSettle();
      expect(tester.widget<FilterChip>(topChip).selected, false);
      await tester.tap(find.text('来源与匹配'));
      await tester.pumpAndSettle();
      expect(find.text('导入 JSON / XML'), findsOneWidget);
      expect(find.text('开发者配置'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(selection.style.modes, contains(CommentMode.top));
      expect(tester.takeException(), isNull);
    });
  }

  test('弹幕支持正则屏蔽、重复刷屏合并与繁体转简体并持久化', () {
    final style = CommentStyle(
      blocked: r'剧透, /^刷屏\d+$/, /[无效正则/',
      mergeDuplicates: true,
      simplifyChinese: true,
    );
    final restored = CommentStyle.fromJson(style.data);
    expect(restored.mergeDuplicates, isTrue);
    expect(restored.simplifyChinese, isTrue);

    final raw = [
      const TimedComment(1000, '這畫質太厲害了', CommentMode.scroll, 0xffffff),
      const TimedComment(2000, '这画质太厉害了', CommentMode.scroll, 0xffffff),
      const TimedComment(3000, '這畫質太厲害了', CommentMode.scroll, 0xffffff),
      const TimedComment(4000, '刷屏123', CommentMode.scroll, 0xffffff),
      const TimedComment(4500, '前方剧透警告', CommentMode.top, 0xffffff),
      const TimedComment(10000, '這畫質太厲害了', CommentMode.scroll, 0xffffff),
    ];
    final out = restored.filter(raw);
    expect(out.map((e) => e.text).toList(), ['这画质太厉害了 ×3', '这画质太厉害了']);
  });
}

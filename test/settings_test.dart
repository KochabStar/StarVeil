import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/enhancement.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';
import 'package:starveil/playback_options.dart';
import 'package:starveil/rule_editor.dart';

import 'rules_test.dart' show apiSearch, fixture;

Source delimited([Json changes = const {}]) {
  final data = fixture('api').data;
  data['chapterApiConfig'] = {
    'request': {'url': 'https://media.example.org/api/shows/@source'},
    'format': 'delimited',
    'roadNamesPath': r'$.names',
    'roadEpisodesPath': r'$.episodes',
    ...changes,
  };
  return Source.parse(jsonEncode(data));
}

void main() {
  test('超分仅随物理视口放大，保持宽高比、两倍和像素数上限', () {
    const sd = Size(320, 180);
    expect(Anime4K.output(sd, const Size(384, 216)), isNull);
    expect(Anime4K.output(sd, const Size(960, 540)), const Size(640, 360));
    expect(Anime4K.output(sd, const Size(480, 720)), const Size(480, 270));
    expect(Anime4K.output(Size.zero, sd), isNull);
    expect(
      Anime4K.output(const Size(3840, 2160), const Size(7680, 4320)),
      isNull,
    );
    expect(UpscaleMode.off.shaders, isEmpty);
    expect(
      UpscaleMode.values.expand((mode) => mode.shaders).toSet(),
      hasLength(6),
    );
  });

  test('设备设置可重新加载，未知档位保持关闭，单季设置优先', () {
    final db = sqlite3.openInMemory();
    final lib = Library(db);
    expect(lib.upscale, UpscaleMode.off);
    expect(UpscaleMode.parse('unknown'), UpscaleMode.off);
    expect(lib.hardwareDecode, isTrue);
    lib.setHardwareDecode(false);
    lib.setCacheComments(false);
    lib.setStartTab(2);
    lib.setLargePosters(true);
    lib.setDark(false);
    lib.setSeekSeconds(15);
    lib.setUpscale(UpscaleMode.balanced);
    lib.setPlaybackOptions('season', const PlaybackOptions(intro: 45));
    lib.setDefaults(const PlaybackOptions(intro: 20, autoplay: true));
    final loaded = Library(db);
    addTearDown(loaded.dispose);
    expect(loaded.upscale, UpscaleMode.balanced);
    expect(loaded.hardwareDecode, isFalse);
    expect(loaded.downloads.cacheComments, isFalse);
    expect(loaded.startTab, 2);
    expect(loaded.largePosters, isTrue);
    expect(loaded.dark.value, isFalse);
    expect(loaded.seekSeconds, 15);
    expect(loaded.optionsFor('season').intro, 45);
    expect(loaded.optionsFor('season').autoplay, isFalse);
    expect(loaded.optionsFor('new').intro, 20);
    expect(loaded.optionsFor('new').autoplay, isTrue);
  });

  test('分隔字符串按原始线路和集序套用模板，空项和坏项不重排', () async {
    final s = delimited({
      'episodePage': {
        'url': '/watch/@roadNumber/@episodeIndex',
        'query': {'v': '@episodeUrl'},
      },
    });
    final entry = (await s.lookup('潮汐', read: (_) async => apiSearch)).single;
    final lines = await s.expand(
      entry,
      read: (_) async => jsonEncode({
        'names': r'高清$$$备用$$$高清',
        'episodes': r'01$a#坏项#02$b$c$$$$$$01$d#SP1$f',
      }),
    );
    expect(lines.map((b) => Uri.parse(b.url).path), [
      '/watch/1/0',
      '/watch/1/2',
      '/watch/3/0',
      '/watch/3/1',
    ]);
    expect(Uri.parse(lines[1].url).queryParameters['v'], r'b$c');
    expect(lines[0].key, isNot(lines[2].key));
    expect(lines.last.kind, 'special');
  });

  test('自定义分隔符与 HTTPS 校验，缺字段、冲突和空分隔符拒绝安装', () async {
    final s = delimited({
      'roadSeparator': '|',
      'fieldSeparator': '=>',
      'episodeSeparator': ';',
    });
    final entry = (await s.lookup('潮汐', read: (_) async => apiSearch)).single;
    final lines = await s.expand(
      entry,
      read: (_) async => jsonEncode({
        'episodes': '1=>/one.mp4;2=>http://example.org/2.mp4;3=>https://[oops/3|预告=>/preview.mp4',
      }),
    );
    expect(lines, hasLength(2));
    expect(lines.first.url, 'https://media.example.org/one.mp4');
    expect(lines.last.pending, isTrue);
    for (final change in [
      {'roadEpisodesPath': ''},
      {'roadSeparator': ''},
      {'fieldSeparator': '#'},
    ]) {
      expect(() => delimited(change), throwsFormatException);
    }
  });

  test('规则链接与 JSON 数组逐条解码，重复标识或错误编码不可安装', () {
    final a = delimited(), b = fixture('xpath');
    String link(Source s) =>
        'kazumi://${base64Encode(utf8.encode(jsonEncode(s.data)))}';
    expect(readRuleText('${link(a)}\n${link(b)}').map((s) => s.id), [
      a.id,
      b.id,
    ]);
    expect(readRuleText(jsonEncode([a.data, b.data])), hasLength(2));
    expect(() => readRuleText('${link(a)}\n${link(a)}'), throwsFormatException);
    expect(() => readRuleText('kazumi://%XY'), throwsFormatException);
    expect(() => readRuleText('[]'), throwsFormatException);
    final wrapped = link(a).replaceRange(25, 25, '\r\n ');
    expect(readRuleText('$wrapped\n${link(b)}').map((s) => s.id), [a.id, b.id]);
    expect(
      readRuleText('KAZUMI://${Uri.encodeComponent(link(a).substring(9))}')
          .single
          .data,
      a.data,
    );
  });

  testWidgets('批量预览只安装确认项，分享前确认，编辑后可回退', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    final a = delimited(), b = fixture('xpath');
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(StarVeil(lib));

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('来源与设置'));
    await tap(find.text('规则管理'));
    await tap(find.text('新建或粘贴规则'));
    await tester.enterText(
      find.byType(TextField),
      jsonEncode([a.data, b.data]),
    );
    await tap(find.text('校验并预览'));
    await tap(find.text(a.name));
    await tap(find.text('确认添加'));
    await tap(find.text(b.name));
    await tap(find.text('取消'));
    expect(lib.sources.keys, [a.id]);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(find.byTooltip('编辑与分享规则'));
    await tester.enterText(
      find.byType(TextField),
      jsonEncode({...a.data, 'version': '2.0'}),
    );
    await tap(find.byTooltip('复制已安装规则'));
    await tap(find.text('取消'));
    expect(copied, isNull);
    await tap(find.byTooltip('复制已安装规则'));
    await tap(find.text('确认复制'));
    expect(copied, startsWith('kazumi://'));
    expect(readRuleText(copied!).single.data, a.data);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tap(find.text('校验并预览'));
    await tap(find.text('确认替换'));
    expect(lib.sources[a.id]!.data['version'], '2.0');
    await tap(find.text('回退版本'));
    await tap(find.text('恢复'));
    expect(lib.sources[a.id]!.data, a.data);
  });

  testWidgets('设置跨宽度保留弹幕草稿，操作、下载和界面选项会实际生效', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await tester.pumpWidget(StarVeil(lib));
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('来源与设置'));
    await tap(find.text('弹幕设置'));
    await tester.enterText(find.byType(TextFormField), '片尾剧透');
    tester.view.physicalSize = const Size(1024, 720);
    await tester.pumpAndSettle();
    expect(find.text('片尾剧透'), findsOneWidget);
    expect(lib.commentStyle.blocked, isEmpty);
    await tap(find.text('保存'));
    expect(lib.commentStyle.blocked, '片尾剧透');
    await tap(find.text('操作设置'));
    await tap(find.text('15 秒'));
    expect(lib.seekSeconds, 15);
    await tap(find.text('下载设置'));
    await tap(find.text('缓存规则弹幕'));
    expect(lib.downloads.cacheComments, isFalse);
    await tap(find.text('外观设置'));
    await tap(find.text('片库'));
    await tap(find.text('大海报'));
    expect(lib.largePosters, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      2,
    );
  });

  testWidgets('切换窗口宽度仍停留在超分页，重置不覆盖本季设置或无痕状态', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 760);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    lib.setPlaybackOptions('season', const PlaybackOptions(intro: 45));
    lib.setDefaults(const PlaybackOptions(autoplay: true));
    lib.privacy(true);
    await tester.pumpWidget(StarVeil(lib));
    await tester.tap(find.byTooltip('来源与设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('超分辨率'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('均衡 · CNN M'));
    tester.view.physicalSize = const Size(360, 760);
    await tester.pumpAndSettle();
    expect(find.text('Anime4K 档位'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Anime4K · 均衡'), findsOneWidget);
    await tester.ensureVisible(find.text('恢复默认播放设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认播放设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(lib.optionsFor('season').intro, 45);
    expect(lib.private, isTrue);
    expect(lib.defaults.autoplay, isFalse);
    expect(lib.upscale, UpscaleMode.off);
  });

  for (final width in [360.0, 1280.0]) {
    testWidgets('设置按宽度切换导航，保存超分与默认连播，添加规则前需要确认 $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final lib = Library(sqlite3.openInMemory());
      addTearDown(lib.dispose);
      await tester.pumpWidget(StarVeil(lib));
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('来源与设置'));
      if (width <= 600) {
        expect(find.text('超分辨率'), findsNothing);
        await tap(find.text('播放设置'));
      }
      expect(find.text('解码与渲染'), findsOneWidget);
      await tap(find.text('超分辨率'));
      await tap(find.text('高画质 · CNN VL'));
      expect(lib.upscale, UpscaleMode.quality);
      await tap(find.text('均衡 · CNN M'));
      expect(lib.upscale, UpscaleMode.balanced);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Anime4K · 均衡'), findsOneWidget);
      await tap(find.text('硬件解码'));
      expect(lib.hardwareDecode, isFalse);
      await tap(find.text('自动连播'));
      expect(lib.defaults.autoplay, isTrue);
      await tap(find.text('恢复默认播放设置'));
      await tap(find.text('取消'));
      expect(lib.defaults.autoplay, isTrue);
      if (width <= 600) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      await tap(find.text('规则管理'));
      await tap(find.text('新建或粘贴规则'));
      await tester.enterText(
        find.byType(TextField),
        jsonEncode(delimited().data),
      );
      await tap(find.text('校验并预览'));
      expect(find.textContaining('API 分隔字符串'), findsOneWidget);
      expect(lib.sources, isEmpty);
      await tap(find.text('取消'));
      expect(lib.sources, isEmpty);
      await tap(find.text('校验并预览'));
      await tap(find.text('确认添加'));
      expect(lib.sources, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }
}

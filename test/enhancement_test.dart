import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:starveil/enhancement.dart';
import 'package:starveil/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('所有超分模式均可持久化解析并按对应放大阈值计算输出尺寸', () {
    for (final mode in UpscaleMode.values) {
      expect(UpscaleMode.parse(mode.name), mode);
    }
    expect(UpscaleMode.parse('unknown'), UpscaleMode.off);

    const src = Size(1280, 720);
    // 1.15x 仅触发 CAS / FSR，不触发 Anime4K (1.2x) 或 ArtCNN (1.3x)
    const slight = Size(1472, 828);
    expect(Anime4K.output(src, slight, mode: UpscaleMode.off), isNull);
    expect(Anime4K.output(src, slight, mode: UpscaleMode.cas), isNotNull);
    expect(Anime4K.output(src, slight, mode: UpscaleMode.fsr), isNotNull);
    expect(Anime4K.output(src, slight, mode: UpscaleMode.balanced), isNull);
    expect(Anime4K.output(src, slight, mode: UpscaleMode.artCnn), isNull);

    // 1.25x 触发 Anime4K，不触发 ArtCNN
    const mid = Size(1600, 900);
    expect(Anime4K.output(src, mid, mode: UpscaleMode.light), isNotNull);
    expect(Anime4K.output(src, mid, mode: UpscaleMode.artCnn), isNull);

    // 1.5x (720p -> 1080p) 全部触发
    const fullHd = Size(1920, 1080);
    expect(Anime4K.output(src, fullHd, mode: UpscaleMode.artCnn), fullHd);
    expect(Anime4K.output(src, fullHd, mode: UpscaleMode.artCnnHigh), fullHd);
  });

  test('全部超分档位的着色器资源都能加载写入临时目录且兼容 vo=libmpv', () async {
    final dir = await Directory.systemTemp.createTemp('starveil_shaders_');
    addTearDown(() => dir.delete(recursive: true));

    for (final mode in UpscaleMode.values) {
      final paths = await Anime4K.prepare(mode, dir, android: false);
      expect(paths, hasLength(mode.assetShaders.length));
      for (final p in paths) {
        final f = File(p);
        expect(await f.exists(), isTrue);
        expect(await f.length(), greaterThan(500));
        final content = await f.readAsString();
        expect(content.contains('//!PARAM'), isFalse);
        expect(content.contains('linearize('), isFalse);
      }
    }
    // Android 端 CAS 使用 1:1 CAS.glsl，且不含 //!COMPUTE
    final androidCas = await Anime4K.prepare(
      UpscaleMode.cas,
      dir,
      android: true,
    );
    expect(androidCas, hasLength(1));
    expect(androidCas.single.endsWith('CAS.glsl'), isTrue);
    final androidCasContent = await File(androidCas.single).readAsString();
    expect(androidCasContent.contains('//!COMPUTE'), isFalse);
    expect(UpscaleMode.fsr.supportedOnAndroid, isFalse);
    expect(UpscaleMode.artCnn.supportedOnAndroid, isFalse);
  });

  testWidgets('分组超分选择器展示影视与动漫预设并可正常切换', (tester) async {
    var current = UpscaleMode.off;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: SingleChildScrollView(
              child: UpscaleChoices(
                current,
                (m) => setState(() => current = m),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('影视与通用'), findsOneWidget);
    expect(find.text('动漫专用'), findsOneWidget);
    expect(find.text('通用超分 · AMD FSR'), findsOneWidget);
    expect(find.text('影视画质 · ArtCNN C4F16'), findsOneWidget);
    expect(find.text('动漫均衡 · Anime4K M'), findsOneWidget);

    await tester.tap(find.text('影视画质 · ArtCNN C4F16'));
    await tester.pumpAndSettle();
    expect(current, UpscaleMode.artCnn);
  });
}

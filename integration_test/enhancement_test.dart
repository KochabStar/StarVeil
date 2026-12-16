import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/enhancement.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';

// 对同一暂停帧只比较视频区域，不保存画面。避免把输出尺寸变化当成超分生效。
Future<Uint8List> _videoPixels(WidgetTester tester, GlobalKey paint) async {
  await tester.pump(const Duration(milliseconds: 450));
  final bounds = tester.getRect(find.byType(Video));
  final root =
      paint.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await root.toImage();
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final pixels = data.buffer.asUint8List();
    final width = bounds.width.floor();
    final height = bounds.height.floor();
    final frame = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      final start =
          (bounds.top.floor() + y) * image.width + bounds.left.floor();
      for (var x = 0; x < width; x++) {
        frame[y * width + x] = pixels[4 * (start + x) + 1];
      }
    }
    return frame;
  } finally {
    image.dispose();
  }
}

int _difference(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var count = 0;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) count++;
  }
  return count;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  testWidgets('Windows 超分默认值、原生着色器、渲染尺寸和本次播放覆盖', (tester) async {
    final sample = File(const String.fromEnvironment('SAMPLE'));
    expect(sample.existsSync(), isTrue);
    final dir = Directory.fromUri(sample.parent.uri.resolve('shader-check/'));
    await dir.create(recursive: true);
    final lib = Library(sqlite3.openInMemory(), shaderDirectory: dir);
    addTearDown(lib.dispose);
    final file = Binding.local(sample.path, '测试样片');
    lib.record(
      Watch(
        file.item,
        file,
        const Duration(seconds: 1),
        const Duration(seconds: 12),
        false,
      ),
    );
    lib.setHardwareDecode(false);
    lib.setUpscale(UpscaleMode.light);
    final paint = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: paint, child: StarVeil(lib)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续观看'));
    Future<void> waitFor(String text) async {
      for (var i = 0; i < 60 && find.text(text).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(find.text(text), findsOneWidget);
    }

    await waitFor('超分 · 轻量');
    await tester.pump(const Duration(milliseconds: 600));
    final controller = tester.widget<Video>(find.byType(Video)).controller;
    final native = controller.player.platform as NativePlayer;
    expect(
      await native.getProperty('glsl-shaders'),
      contains('Upscale_CNN_x2_S.glsl'),
    );
    expect(await native.getProperty('hwdec'), 'no');
    final size = controller.rect.value!.size;
    expect(size.width, greaterThan(320 * 1.2));
    await tester.tap(find.byTooltip('暂停'));
    await tester.pump(const Duration(milliseconds: 300));
    final paths = await Anime4K.prepare(UpscaleMode.light, dir);
    final both = await _videoPixels(tester, paint);
    await native.setProperty('glsl-shaders', paths.first);
    final restore = await _videoPixels(tester, paint);
    await native.setProperty('glsl-shaders', '');
    final raw = await _videoPixels(tester, paint);
    await native.setProperty('glsl-shaders', paths.join(';'));
    final again = await _videoPixels(tester, paint);
    expect(controller.rect.value!.size, size);
    final noise = _difference(both, again);
    expect(_difference(both, restore), greaterThan(noise + 100));
    expect(_difference(restore, raw), greaterThan(noise + 100));

    var last = UpscaleMode.light;
    for (final mode in [
      UpscaleMode.balanced,
      UpscaleMode.quality,
      UpscaleMode.off,
    ]) {
      final button = find.text('超分 · ${last.label}');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 450));
      expect(
        find.textContaining(
          '片源 320×180 · 当前输出 ${size.width.toInt()}×${size.height.toInt()}',
        ),
        findsOneWidget,
      );
      final radio = find.widgetWithText(
        RadioListTile<UpscaleMode>,
        mode == UpscaleMode.off ? '关闭' : '${mode.label} · CNN ${mode.model}',
      );
      await tester.ensureVisible(radio);
      await tester.tap(radio);
      await tester.pump();
      await tester.tap(find.text('应用'));
      await waitFor('超分 · ${mode.label}');
      await tester.pump(const Duration(milliseconds: 450));
      final list = await native.getProperty('glsl-shaders');
      for (final name in mode.shaders) {
        expect(list, contains(name));
      }
      if (mode == UpscaleMode.off) expect(list, isEmpty);
      expect(controller.player.state.playing, isFalse);
      expect(lib.upscale, UpscaleMode.light);
      last = mode;
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

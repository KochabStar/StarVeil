import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/player.dart';
import 'package:starveil/site_player.dart';

// 单线路隔离验证，避免播放器自动回退到另一条可用线路造成误判。
Future<String> checkNativePlayback(
  WidgetTester tester,
  Library lib,
  Binding line,
  Uri media, {
  ResolvedMedia? resolved,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpWidget(
    MaterialApp(
      home: PlayerPage(
        lib,
        Episode(line, [line]),
        fromSite: resolved == null ? (line: line, media: media) : null,
        resolvedSite: resolved == null ? null : (line: line, media: resolved),
      ),
    ),
  );
  final player = tester.widget<Video>(find.byType(Video)).controller.player;
  final released = Completer<void>();
  final subscription = player.stream.position.listen(
    (_) {},
    onDone: released.complete,
  );
  try {
    await player.setVolume(0);
    final pause = find.byTooltip('暂停');
    for (var i = 0; i < 110 && pause.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (find.byType(Video).evaluate().isEmpty) break;
    }
    // 播放器在 waitUntilFirstFrameRendered 完成后才显示暂停按钮。
    if (pause.evaluate().isEmpty) return 'native-no-frame';
    final start = player.state.position;
    const advance = Duration(seconds: 5);
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (i >= 24 && player.state.position - start >= advance) break;
    }
    if (player.state.position - start < advance || pause.evaluate().isEmpty) {
      return 'native-stalled';
    }
    await tester.tap(pause);
    await tester.pump(const Duration(milliseconds: 450));
    final saved = lib.history[line.item];
    if (saved == null ||
        saved.line.key != line.key ||
        saved.line.url != line.url ||
        saved.position < start + advance) {
      return 'native-progress-mismatch';
    }
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 300));
    await subscription.cancel();
  }
  return released.isCompleted ? 'native-sustained' : 'native-not-released';
}

import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/library.dart';
import 'package:starveil/site_player.dart';

import 'rules_test.dart' show fixture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const window = MethodChannel('app.starveil/window');
  const site = MethodChannel('app.starveil/site_player');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  testWidgets('Windows 最小窗口、大字号与长线路名保留网页操作和窗口手势', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final source = fixture('xpath');
    final lib = Library(sqlite3.openInMemory())..install(source);
    final commands = <String>[];
    final initial = Completer<bool>();
    final events = <MethodCall>[];
    messenger.setMockMethodCallHandler(window, (call) async {
      commands.add(call.method);
      if (call.method == 'isMaximized') return initial.future;
      if (call.method == 'close') throw PlatformException(code: 'closed');
      return null;
    });
    messenger.setMockMethodCallHandler(site, (call) async {
      events.add(call);
      if (call.method == 'reload') return false;
      return null;
    });
    addTearDown(() async {
      messenger.setMockMethodCallHandler(window, null);
      messenger.setMockMethodCallHandler(site, null);
      lib.dispose();
      await tester.binding.setSurfaceSize(null);
    });
    Future<void> state(Object value) async {
      await messenger.handlePlatformMessage(
        window.name,
        window.codec.encodeMethodCall(MethodCall('maximized', value)),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    try {
      await tester.binding.setSurfaceSize(const Size(520, 340));
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(520, 340),
              textScaler: TextScaler.linear(2.5),
            ),
            child: SitePlayer(
              lib,
              source,
              Uri.parse('https://media.example.org/watch'),
              playback: true,
              routeName: '自定义超长线路名称' * 20,
              onChooseLine: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(events.single.method, 'open');
      expect(
        events.single.arguments['width'],
        (520 * tester.view.devicePixelRatio).round(),
      );
      for (final label in [
        '关闭网页',
        '网页换线',
        '切换到原生播放器',
        '网页后退',
        '刷新网页',
        '最小化',
        '最大化',
        '关闭窗口',
      ]) {
        expect(find.byTooltip(label).hitTestable(), findsOneWidget);
      }
      await state(true);
      initial.complete(false);
      await state('bad');
      expect(find.byTooltip('还原'), findsOneWidget);
      await tester.tap(find.byTooltip('还原'));
      await state(false);
      await tester.tap(find.byTooltip('最大化'));
      await tester.tap(find.byTooltip('最小化'));
      await tester.tap(find.byTooltip('关闭窗口'));
      final title = find.byKey(const ValueKey('window-drag-area'));
      await tester.drag(title, const Offset(50, 0));
      await tester.tap(title, buttons: kSecondaryMouseButton);
      await tester.tap(title);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(
        commands,
        containsAllInOrder([
          'maximize',
          'maximize',
          'minimize',
          'close',
          'drag',
          'menu',
          'maximize',
        ]),
      );
      await tester.tap(find.byTooltip('刷新网页'));
      await tester.pumpAndSettle();
      expect(events.last.method, 'close');
      expect(find.text('重新打开'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

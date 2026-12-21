import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Windows 默认启动能通过插件定位片库目录', (tester) async {
    // 只验证目录插件，避免测试打开或写入用户的数据库。
    final dir = await getApplicationSupportDirectory();
    expect(dir.isAbsolute, isTrue);
    expect(await dir.exists(), isTrue);
  }, skip: !Platform.isWindows);

  testWidgets('Windows 无系统标题栏，最大化和还原保留应用操作区', (tester) async {
    const channel = MethodChannel('app.starveil/window');
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    Future<List<Object?>> geometry() async =>
        (await channel.invokeListMethod<Object?>('frameGeometry'))!;
    Future<void> waitFor(String tooltip) async {
      for (
        var i = 0;
        i < 40 && find.byTooltip(tooltip).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 75));
      }
      await tester.pumpAndSettle();
      expect(find.byTooltip(tooltip), findsOneWidget);
    }

    final initial = await geometry();
    expect(initial.first, 0);
    expect(initial.sublist(5), [true, true]);
    expect(find.byTooltip('关闭窗口'), findsOneWidget);
    expect(find.byTooltip('最小化'), findsOneWidget);
    await tester.tap(find.byTooltip('最大化'));
    await waitFor('还原');
    final maximized = await geometry();
    expect(maximized.sublist(1, 3), maximized.sublist(3, 5));
    expect(maximized.sublist(5), [false, false]);
    final drag = find.byKey(const ValueKey('window-drag-area'));
    await tester.tap(drag);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(drag);
    await waitFor('最大化');
    expect((await geometry()).sublist(0, 3), initial.sublist(0, 3));
    await tester.tap(find.byTooltip('来源与设置'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('关闭窗口'), findsOneWidget);
    expect(find.byTooltip('最小化'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isWindows || !kDebugMode);
}

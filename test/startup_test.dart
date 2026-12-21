import 'dart:io';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';

void main() {
  testWidgets('目录插件未注册时提示更新应用，不误报片库占用', (tester) async {
    await tester.pumpWidget(
      LibraryStartup(() async => throw MissingPluginException('private.db')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('应用缺少目录插件'), findsOneWidget);
    expect(find.textContaining('占用'), findsNothing);
    expect(find.textContaining('private.db'), findsNothing);
  });

  testWidgets('打开片库失败提供重试，错误页不显示本机路径或数据库内容', (tester) async {
    var attempts = 0;
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await tester.pumpWidget(
      LibraryStartup(() async {
        if (++attempts == 1) {
          throw const FileSystemException('只读', 'private.db');
        }
        return lib;
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('无法打开本机片库'), findsOneWidget);
    expect(find.textContaining('private.db'), findsNothing);
    await tester.tap(find.text('重新打开片库'));
    await tester.pumpAndSettle();
    expect(find.text('打开文件'), findsOneWidget);
    expect(attempts, 2);
    expect(tester.takeException(), isNull);
  });

  test('独立片库重启保留收藏，不与其他目录共享', () async {
    final root = await Directory('build').createTemp('startup-');
    addTearDown(() => root.delete(recursive: true));
    final first = await openLibrary(root);
    first.favorite(Binding.local('local.mp4', '本地'));
    first.dispose();
    final second = await openLibrary(root);
    addTearDown(second.dispose);
    final separate = await openLibrary(Directory('${root.path}/another'));
    addTearDown(separate.dispose);
    expect(second.favorites.values.single.title, '本地');
    expect(separate.favorites, isEmpty);
  });
}

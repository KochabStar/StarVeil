import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';

import 'starveil_test.dart' show source, watch;

class _TestLibrary extends Library {
  _TestLibrary() : super(sqlite3.openInMemory());
  final pending = Completer<String>();
  final requests = <String>[];
  int retries = 0;

  @override
  Future<List<Binding>> searchSource(
    Source s,
    String query, {
    ReadUrl read = readRuleUrl,
  }) => super.searchSource(
    s,
    query,
    read: (uri) async {
      requests.add(s.id);
      if (query == '旧') return pending.future;
      if (s.id == 'b' && retries++ == 0) throw const SocketException('offline');
      return jsonEncode([
        {
          'series': 'demo',
          'id': '3',
          'title': '同名作品',
          'episode': 3,
          'year': s.id == 'a' ? 2023 : 2026,
          'url': 'https://example.org/3.mp4',
        },
      ]);
    },
  );
}

void main() {
  testWidgets('T02 新查询优先，单源失败可重试，同名不同年份分开显示', (tester) async {
    final lib = _TestLibrary();
    addTearDown(lib.dispose);
    for (final id in ['a', 'b', 'c']) {
      lib.install(
        Source.parse(
          jsonEncode({
            'name': id,
            'version': 1,
            'id': id,
            'search': 'https://example.org/?q={query}',
          }),
        ),
      );
    }
    lib.enable('c', false);
    await tester.pumpWidget(StarVeil(lib));
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    for (final keyword in ['旧', '同名']) {
      await tester.enterText(find.byType(TextField), keyword);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('同名作品'), findsOneWidget);
    expect(find.textContaining('1 个失败'), findsOneWidget);
    await tester.tap(find.text('b 连接失败 · 重试'));
    await tester.pumpAndSettle();
    lib.pending.complete(jsonEncode(source('old').data['items']));
    await tester.pumpAndSettle();
    expect(lib.requests, ['a', 'b', 'a', 'b', 'b']);
    expect(lib.remote, hasLength(2));
    expect(find.text('同名作品'), findsNWidgets(2));
    expect(find.text('2023 · a'), findsOneWidget);
    expect(find.text('2026 · b'), findsOneWidget);
    expect(find.textContaining('0 个失败'), findsOneWidget);
    expect(lib.works.any((b) => b.title == '潮汐列车'), isFalse);
  });

  testWidgets('T06 / T08 取消收藏可撤销，历史按标题与集号本机筛选，清空恢复顺序', (tester) async {
    final lib = _TestLibrary();
    addTearDown(lib.dispose);
    final s = source('a');
    final first = s.items.first, last = s.items.last;
    final file = Binding.local('sample.mp4', '本机样片');
    lib.install(s);
    lib.favorite(first);
    lib.record(watch(first));
    lib.record(watch(file));
    lib.record(watch(last));
    await tester.pumpWidget(StarVeil(lib));
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已收藏'));
    await tester.pumpAndSettle();
    expect(lib.favorites, isEmpty);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(lib.favorites.keys, [first.work]);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('片库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('历史'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField);
    await tester.enterText(input, '潮汐');
    await tester.pumpAndSettle();
    expect(find.text('潮汐列车'), findsNWidgets(2));
    expect(find.text('本机样片'), findsNothing);
    await tester.enterText(input, '第 3 集');
    await tester.pumpAndSettle();
    expect(find.text('潮汐列车'), findsOneWidget);
    expect(find.textContaining('第 1 集'), findsNothing);
    await tester.enterText(input, '');
    await tester.pumpAndSettle();
    final thirdY = tester.getTopLeft(find.textContaining('第 3 集')).dy;
    final fileY = tester.getTopLeft(find.text('本机样片')).dy;
    final firstY = tester.getTopLeft(find.textContaining('第 1 集')).dy;
    expect(thirdY, lessThan(fileY));
    expect(fileY, lessThan(firstY));
    expect(lib.requests, isEmpty);
    expect(lib.recent.map((w) => w.item), [last.item, file.item, first.item]);
  });
}

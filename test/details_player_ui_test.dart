import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/bangumi.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';
import 'package:starveil/theme.dart';

void main() {
  test('Subject 解析并持久化评分人数、1-10 评分分布与标签', () {
    final subject = Subject.parse({
      'id': 400123,
      'type': 2,
      'name': 'FX Senshi Kurumi-chan',
      'name_cn': 'FX战士久留美',
      'date': '2026-10-01',
      'summary': '大学生福贺久留美踏入外汇保证金交易世界的故事。',
      'eps': 12,
      'rating': {
        'rank': 3893,
        'score': 6.7,
        'total': 21983,
        'count': {
          '1': 100,
          '2': 120,
          '3': 200,
          '4': 400,
          '5': 1200,
          '6': 6000,
          '7': 9800,
          '8': 3200,
          '9': 600,
          '10': 363,
        },
      },
      'tags': [
        {'name': '2026年10月', 'count': 1322},
        {'name': '漫画改', 'count': 1311},
        {'name': '漫画改', 'count': 999},
      ],
    });
    expect(subject, isNotNull);
    expect(subject!.ratingTotal, 21983);
    expect(subject.ratingCounts, hasLength(10));
    expect(subject.ratingCounts[6], 9800);
    expect(subject.tags.map((t) => '${t.name}:${t.count}'), [
      '2026年10月:1322',
      '漫画改:1311',
    ]);
    final restored = Subject.parse(subject.json);
    expect(restored?.ratingTotal, 21983);
    expect(restored?.ratingCounts, subject.ratingCounts);
    expect(restored?.tags.length, 2);
  });

  for (final size in [const Size(1280, 800), const Size(360, 760)]) {
    testWidgets('详情页展示头图信息、评分透视、简介标签与分集切换（${size.width.round()}px）', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final subject = Subject.parse({
        'id': 400123,
        'type': 2,
        'name': 'FX Senshi Kurumi-chan',
        'name_cn': 'FX战士久留美',
        'date': '2026-10-01',
        'summary': '大学生福贺久留美踏入外汇保证金交易世界的故事。',
        'eps': 12,
        'rating': {
          'rank': 3893,
          'score': 6.7,
          'total': 21983,
          'count': {
            '1': 10,
            '2': 20,
            '3': 30,
            '4': 40,
            '5': 120,
            '6': 600,
            '7': 980,
            '8': 320,
            '9': 60,
            '10': 36,
          },
        },
        'tags': [
          {'name': '2026年10月', 'count': 1322},
          {'name': '漫画改', 'count': 1311},
        ],
      })!;
      final lib = Library(
        sqlite3.openInMemory(),
        bangumiRequest: (_, _) async => subject.json,
      );
      addTearDown(lib.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(dark: true),
          home: Details(lib, subject.reference, online: subject),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('FX战士久留美'), findsOneWidget);
      expect(find.text('2026-10-01'), findsOneWidget);
      expect(find.text('21983 人评分:'), findsOneWidget);
      expect(find.text('#3893'), findsOneWidget);
      expect(find.text('简介'), findsOneWidget);
      expect(find.text('标签'), findsOneWidget);
      expect(find.text('2026年10月'), findsOneWidget);
      expect(find.text('1322'), findsOneWidget);
      final vertical = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(
        find.text('评分透视:'),
        120,
        scrollable: vertical,
      );
      expect(find.text('评分透视:'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选集'));
      await tester.pumpAndSettle();
      expect(find.text('标签'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}

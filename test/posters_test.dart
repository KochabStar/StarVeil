import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/bangumi.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';
import 'package:starveil/posters.dart';

void main() {
  void setupWindow(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('海报不叠加播放按钮，单击看详情，长按直接播放', (tester) async {
    final actions = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 160,
            child: PosterCard(
              title: '样本',
              poster: const Poster(1),
              subtitle: const Text('测试来源'),
              badge: '#1',
              onTap: () => actions.add('详情'),
              onPlay: () => actions.add('播放'),
            ),
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    expect(find.text('#1'), findsOneWidget);
    final poster = find.byType(Poster);
    await tester.tapAt(tester.getTopRight(poster) + const Offset(-24, 24));
    await tester.longPress(poster);
    expect(actions, ['详情', '播放']);
  });

  testWidgets('本地海报不补发图片请求，窗口跨过侧栏阈值时保留搜索和历史入口', (tester) async {
    setupWindow(tester);
    var requests = 0;
    final previous = debugNetworkImageHttpClientProvider;
    debugNetworkImageHttpClientProvider = () {
      requests++;
      throw StateError('本机页面不应加载远程封面');
    };
    addTearDown(() => debugNetworkImageHttpClientProvider = previous);
    final lib = Library(
      sqlite3.openInMemory(),
      bangumiRequest: (_, _) async {
        requests++;
        return [];
      },
    );
    addTearDown(lib.dispose);
    for (var i = 1; i <= 8; i++) {
      lib.favorite(
        Subject.parse({
          'id': i,
          'name_cn': '本机收藏 $i',
          'images': {'common': 'https://lain.bgm.tv/pic/$i.jpg'},
        })!.reference,
      );
    }
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    final cards = find.byType(PosterCard);
    expect(
      tester.getTopLeft(cards.at(2)).dy,
      tester.getTopLeft(cards.first).dy,
    );
    expect(
      tester.getTopLeft(cards.at(3)).dy,
      greaterThan(tester.getTopLeft(cards.first).dy),
    );
    await tester.tap(find.byTooltip('搜索作品'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('仅搜索本机记录'));
    await tester.enterText(find.byType(TextField), '收藏 7');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    for (final w in [720.0, 1280.0, 390.0]) {
      tester.view.physicalSize = Size(w, 800);
      await tester.pumpAndSettle();
      expect(
        find.byType(NavigationRail),
        w >= 720 ? findsOneWidget : findsNothing,
      );
      expect(find.text('收藏 7'), findsOneWidget);
      expect(find.text('本机收藏 7'), findsOneWidget);
      expect(find.text('本机收藏 8'), findsNothing);
      expect(find.text('不会请求在线服务'), findsOneWidget);
    }
    await tester.tap(find.byTooltip('观看历史'));
    await tester.pumpAndSettle();
    expect(find.text('搜索本机片名或集号'), findsOneWidget);
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(find.text('本机收藏 1'), findsOneWidget);
    expect(requests, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('放送表星期切换复用同一次请求，大字号时海报自动减列', (tester) async {
    setupWindow(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    var requests = 0;
    final lib = Library(
      sqlite3.openInMemory(),
      bangumiRequest: (uri, _) async {
        requests++;
        return [
          for (var day = 1; day <= 7; day++)
            {
              'weekday': {'id': day},
              'items': [
                for (var i = 1; i <= 4; i++)
                  {'id': day * 10 + i, 'name_cn': '第 $day 天的很长很长的标题 $i'},
              ],
            },
        ];
      },
    );
    addTearDown(lib.dispose);
    await tester.pumpWidget(StarVeil(lib));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新番时间表'));
    await tester.pumpAndSettle();
    for (final (day, label) in [(1, '一'), (7, '日')]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text('第 $day 天的很长很长的标题 1'), findsOneWidget);
      final cards = find.byType(PosterCard);
      expect(
        tester.getTopLeft(cards.at(1)).dy,
        tester.getTopLeft(cards.first).dy,
      );
      expect(
        tester.getTopLeft(cards.at(2)).dy,
        greaterThan(tester.getTopLeft(cards.first).dy),
      );
    }
    expect(requests, 1);
    expect(tester.takeException(), isNull);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:starveil/catalog.dart';
import 'package:starveil/library.dart';
import 'package:starveil/main.dart';
import 'package:starveil/my_page.dart';

import 'starveil_test.dart' show source, watch;

void main() {
  for (final width in [360.0, 1271.0]) {
    testWidgets('我的按作品与分集去重，入口可操作且不主动请求网络 $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 851);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var requests = 0;
      final lib = Library(
        sqlite3.openInMemory(),
        bangumiRequest: (_, _) async {
          requests++;
          return [];
        },
      );
      addTearDown(lib.dispose);
      final a = source('a'), b = source('b');
      lib.record(watch(a.items.first));
      lib.record(watch(b.items.first));
      lib.record(watch(Binding({...a.items.first.data, 'offline': true})));
      lib.record(watch(a.items[1]));
      lib.privacy(true);
      lib.record(watch(a.items.last));
      lib.privacy(false);
      await tester.pumpWidget(StarVeil(lib));
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      await tap(find.text('我的'));
      expect(find.text('1'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      final wide = width > 900;
      expect(find.text(wide ? '观看统计' : '观看足迹'), findsOneWidget);
      if (wide) {
        expect(
          tester.getTopLeft(find.text('个人中心')).dx,
          lessThan(tester.getTopLeft(find.text('观看统计')).dx),
        );
      }
      await tap(find.text('规则设置'));
      expect(find.text('导入规则文件'), findsOneWidget);
      await back();
      await tap(find.text('离线下载'));
      expect(find.textContaining('还没有下载任务'), findsOneWidget);
      await back();
      await tap(find.text(wide ? '播放' : '播放设置'));
      await tap(find.text('超分辨率'));
      await tap(find.text('动漫轻量 · Anime4K S'));
      expect(lib.upscale.label, '动漫轻量');
      await back();
      await back();
      expect(find.byType(MyPage), findsOneWidget);
      await tap(find.text(wide ? '外观' : '外观设置'));
      await tap(find.text('深色模式'));
      await back();
      expect(
        Theme.of(tester.element(find.byType(MyPage))).brightness,
        Brightness.light,
      );
      await tap(find.text('同步备份'));
      expect(find.text('WebDAV 备份与恢复'), findsOneWidget);
      await back();
      await tap(find.text('存储管理'));
      expect(find.text('图片内存缓存'), findsOneWidget);
      await back();
      await tap(find.text('关于 StarVeil'));
      expect(find.text('开源许可'), findsOneWidget);
      await back();
      await tap(find.byTooltip('全部设置'));
      expect(find.text('同步设置'), findsOneWidget);
      await back();
      await tap(find.text('历史记录'));
      expect(find.text('搜索本机片名或集号'), findsOneWidget);
      expect(find.text('潮汐列车'), findsNWidgets(2));
      expect(requests, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('我的可作为启动页，缩放时保留页面和观看统计', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    lib.setStartTab(3);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(StarVeil(lib));
    for (final width in [1280.0, 360.0, 720.0, 300.0]) {
      tester.view.physicalSize = Size(width, 740);
      tester.platformDispatcher.textScaleFactorTestValue = width < 720
          ? 1.6
          : 1;
      await tester.pumpAndSettle();
      expect(find.text('0'), findsNWidgets(2));
      expect(find.text('观看集数'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}

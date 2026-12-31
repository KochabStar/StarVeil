import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' show NativePlayer, Player;
import 'package:sqlite3/sqlite3.dart';
import 'package:starveil/library.dart';
import 'package:starveil/player_gestures.dart';
import 'package:starveil/player_mpv.dart';
import 'package:starveil/player_surface.dart';
import 'package:starveil/player_tools.dart';
import 'package:starveil/settings.dart';

class _Player extends Fake implements Player {
  _Player(this.platform);
  @override
  final NativePlayer? platform;
}

class _Native extends Fake implements NativePlayer {
  final properties = <String, String>{};
  final commands = <List<String>>[];
  bool fail = false;
  @override
  bool disposed = false;

  @override
  Future<void> setProperty(
    String name,
    String value, {
    bool waitForInitialization = true,
  }) async {
    if (fail) throw StateError('属性不可用');
    properties[name] = value;
  }

  @override
  Future<String> getProperty(
    String name, {
    bool waitForInitialization = true,
  }) async => properties[name]!;

  @override
  Future<void> command(
    List<String> args, {
    bool waitForInitialization = true,
  }) async {
    if (fail) throw StateError('命令不可用');
    commands.add(args);
  }
}

void main() {
  test('长按按设备档位起步，当前倍速已达到时升到 3×', () {
    for (final rate in longPressRates) {
      expect(initialBoostRate(1, rate), rate);
      expect(initialBoostRate(rate, rate), 3);
      expect(initialBoostRate(3, rate), 3);
    }
    expect(initialBoostRate(2.0, 2.5), 2.5);
  });

  test('横移按起始档位切换，触顶触底不越界，下滑超过 64 才锁定', () {
    expect(slideBoostRate(2.0, -47), 2.0);
    expect(slideBoostRate(2.0, -48), 1.5);
    expect(slideBoostRate(2.0, 48), 2.5);
    expect(slideBoostRate(2.0, 96), 3.0);
    expect(slideBoostRate(1.5, 999), 3.0);
    expect(slideBoostRate(3.0, -999), 1.5);
    expect(locksBoost(-100), isFalse);
    expect(locksBoost(64), isFalse);
    expect(locksBoost(65), isTrue);
  });

  testWidgets('右键短按仅在松开时快进，计时和重复事件只触发一次长按，失焦可取消', (tester) async {
    var boosts = 0;
    final arrow = RightArrowHold(() => boosts++);
    arrow.down();
    await tester.pump(const Duration(milliseconds: 259));
    expect(arrow.up(), isTrue);
    expect(boosts, 0);
    arrow.down();
    await tester.pump(const Duration(milliseconds: 260));
    arrow.repeat();
    expect(boosts, 1);
    expect(arrow.up(), isFalse);
    arrow.down();
    arrow.repeat();
    arrow.repeat();
    await tester.pump(const Duration(milliseconds: 500));
    expect(boosts, 2);
    expect(arrow.up(), isFalse);
    arrow.down();
    arrow.cancel();
    arrow.repeat();
    await tester.pump(const Duration(milliseconds: 500));
    expect(boosts, 2);
    expect(arrow.up(), isFalse);
  });

  test('双击按三等分定位，连续一秒内同向叠加，超时或换向重算', () {
    expect(tapZone(99, 300), TapZone.rewind);
    expect(tapZone(100, 300), TapZone.playPause);
    expect(tapZone(199, 300), TapZone.playPause);
    expect(tapZone(200, 300), TapZone.forward);
    final burst = SeekBurst();
    expect(burst.add(15, Duration.zero), 15);
    expect(burst.add(15, const Duration(milliseconds: 900)), 30);
    expect(burst.add(15, const Duration(milliseconds: 1900)), 45);
    expect(burst.add(-15, const Duration(seconds: 2)), -15);
    expect(burst.add(-15, const Duration(seconds: 3)), -30);
    expect(burst.add(-15, const Duration(milliseconds: 4001)), -15);
  });

  test('上滑超过 64 取消，滑回恢复，时间偏移固定以起点为准', () {
    expect(cancelsSeek(-64), isFalse);
    expect(cancelsSeek(-65), isTrue);
    expect(cancelsSeek(-20), isFalse);
    expect(cancelsSeek(90), isFalse);
    const a = Duration(seconds: 314), b = Duration(seconds: 332);
    expect(seekPreview(b, a), '05:32 (+00:18)');
    expect(seekPreview(a, b), '05:14 (-00:18)');
    expect(
      seekPreview(Duration.zero, const Duration(hours: 1)),
      '00:00 (-1:00:00)',
    );
  });

  test('单指方向与左右分区独立判定，双指优先', () {
    expect(
      slideMode(const Offset(3, 4), pointers: 1, left: true),
      SlideMode.pending,
    );
    expect(
      slideMode(const Offset(-6, 1), pointers: 1, left: false),
      SlideMode.seek,
    );
    expect(
      slideMode(const Offset(3, -10), pointers: 1, left: true),
      SlideMode.brightness,
    );
    expect(
      slideMode(const Offset(-3, 10), pointers: 1, left: false),
      SlideMode.volume,
    );
    expect(
      slideMode(Offset.zero, pointers: 2, left: false),
      SlideMode.transform,
    );
  });

  test('双指缩放保持焦点并约束平移，四次旋转和两次镜像还原', () {
    const view = VideoView();
    const size = Size(400, 200);
    const focus = Offset(250, 100);
    final zoomed = view.pinch(size, focus, focus, 2);
    expect(zoomed.pan, const Offset(-50, 0));
    expect(zoomed.zoom, 2);
    expect(zoomed.pinch(size, focus, focus, 2).zoom, 3);
    expect(zoomed.pinch(size, focus, focus, 0.1).zoom, 0.5);
    final moved = view.pinch(size, focus, const Offset(999, -999), 1);
    expect(moved.pan, const Offset(180, -90));
    expect(moved.boundedPan(size / 2), const Offset(90, -45));
    expect(moved.changed, isTrue);
    expect(view.rotate().turns, 1);
    expect(view.mirror().mirrored, isTrue);
    expect(
      view.rotate().rotate().rotate().rotate().mirror().mirror().changed,
      isFalse,
    );
  });

  test('单帧命令及 A-B 小数秒属性，乱序交换，相等拒绝，清除同时写 no', () async {
    final native = _Native();
    final player = _Player(native);
    expect(await stepFrame(player, forward: true), isTrue);
    expect(await stepFrame(player, forward: false), isTrue);
    expect(native.commands, [
      ['frame-step'],
      ['frame-back-step'],
    ]);
    const a = Duration(microseconds: 1250020), b = Duration(seconds: 7);
    final first = const AbLoop().mark(b, start: true)!;
    expect(first.active, isFalse);
    expect(first.mark(b, start: false), isNull);
    expect(await first.apply(player), isTrue);
    expect(native.properties, {'ab-loop-a': '7.000000', 'ab-loop-b': 'no'});
    final loop = first.mark(a, start: false)!;
    expect(loop.active, isTrue);
    expect(loop.a, a);
    expect(loop.b, b);
    expect(await loop.apply(player), isTrue);
    expect(await readMpvProperty(player, 'ab-loop-a'), '1.250020');
    expect(await readMpvProperty(player, 'ab-loop-b'), '7.000000');
    expect(await clearAbLoop(player), isTrue);
    expect(native.properties, {'ab-loop-a': 'no', 'ab-loop-b': 'no'});
    expect(const AbLoop().empty, isTrue);
    final bFirst = const AbLoop().mark(b, start: false)!;
    expect(bFirst.mark(Duration.zero, start: true)!.a, Duration.zero);
  });

  test('mpv 不可用、已释放和原生异常均可安全降级', () async {
    for (final player in [
      _Player(null),
      _Player(_Native()..disposed = true),
      _Player(_Native()..fail = true),
    ]) {
      expect(await stepFrame(player, forward: false), isFalse);
      expect(await readMpvProperty(player, 'missing'), isNull);
      expect(await clearAbLoop(player), isFalse);
    }
  });

  test('设备手势偏好写入 device，重载可用，非法档位与无痕操作不覆盖已保存设置', () {
    final db = sqlite3.openInMemory();
    final lib = Library(db);
    expect(lib.longPressRate, 2.0);
    expect(lib.longPressHaptic, isTrue);
    expect(lib.doubleTapMode, DoubleTapMode.playPauseAndSeek);
    lib.setLongPressRate(2.5);
    lib.setLongPressRate(1.75);
    lib.setLongPressHaptic(false);
    lib.setDoubleTapMode(DoubleTapMode.fullscreen);
    expect(lib.longPressRate, 2.5);
    expect(
      db
          .select("SELECT id FROM library WHERE category='device'")
          .map((r) => r['id']),
      unorderedEquals(['longPressRate', 'longPressHaptic', 'doubleTapMode']),
    );
    lib.privacy(true);
    lib.setLongPressRate(3);
    lib.setLongPressHaptic(true);
    lib.setDoubleTapMode(DoubleTapMode.playPauseAndSeek);
    expect(lib.longPressRate, 3);
    final restored = Library(db);
    addTearDown(restored.dispose);
    expect(restored.longPressRate, 2.5);
    expect(restored.longPressHaptic, isFalse);
    expect(restored.doubleTapMode, DoubleTapMode.fullscreen);
  });

  test('旧设备记录中未知档位和模式均使用默认值', () {
    final db = sqlite3.openInMemory();
    Library(db);
    db.execute('INSERT INTO library VALUES(?,?,?)', [
      'device',
      'longPressRate',
      '9',
    ]);
    db.execute('INSERT INTO library VALUES(?,?,?)', [
      'device',
      'longPressHaptic',
      '"bad"',
    ]);
    db.execute('INSERT INTO library VALUES(?,?,?)', [
      'device',
      'doubleTapMode',
      '"unknown"',
    ]);
    final restored = Library(db);
    addTearDown(restored.dispose);
    expect(restored.longPressRate, 2);
    expect(restored.longPressHaptic, isTrue);
    expect(restored.doubleTapMode, DoubleTapMode.playPauseAndSeek);
  });

  testWidgets('同一手势层接收双击、长按移动、单指横滑和两侧竖滑', (tester) async {
    final input = _Input();
    await tester.pumpWidget(input.surface());
    const point = Offset(700, 220);
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    expect(input.zone, TapZone.forward);
    final finger = await tester.startGesture(const Offset(300, 180));
    await tester.pump(const Duration(milliseconds: 600));
    expect(input.holding, isTrue);
    await finger.moveBy(const Offset(50, 70));
    expect(input.holdDelta, const Offset(50, 70));
    await finger.up();
    expect(input.holding, isFalse);
    final slide = await tester.startGesture(const Offset(100, 180));
    await slide.moveBy(const Offset(80, 0));
    await slide.moveBy(const Offset(0, -90));
    expect(input.preview, const Offset(80, -90));
    expect(input.brightness, 0);
    await slide.up();
    expect(input.ends, [true]);
    await tester.dragFrom(const Offset(100, 200), const Offset(0, -80));
    await tester.dragFrom(point, const Offset(0, 80));
    expect(input.brightness, closeTo(0.36, 0.001));
    expect(input.volume, -40);
    await tester.pumpAndSettle();
  });

  testWidgets('拖动过程增加手指会撤销预览，双指缩放结束不会误触单指跳转', (tester) async {
    final input = _Input();
    await tester.pumpWidget(input.surface());
    final first = await tester.startGesture(const Offset(200, 200));
    await first.moveBy(const Offset(80, 0));
    expect(input.preview, const Offset(80, 0));
    final second = await tester.startGesture(const Offset(480, 200));
    await second.moveBy(const Offset(100, 0));
    await tester.pump();
    expect(input.ends, [false]);
    expect(input.view.zoom, closeTo(1.5, 0.001));
    await second.up();
    await first.moveBy(const Offset(130, 0));
    await first.up();
    expect(input.ends, [false]);
    expect(input.volume, 0);
    expect(input.brightness, 0);
    final cancelled = await tester.startGesture(const Offset(200, 200));
    await cancelled.moveBy(const Offset(80, 0));
    await cancelled.cancel();
    expect(input.ends, [false, false]);
    await tester.pumpAndSettle();
  });

  testWidgets('A-B 标记按进度显示，播放工具可从更多菜单选中', (tester) async {
    final loop = const AbLoop()
        .mark(const Duration(seconds: 8), start: false)!
        .mark(const Duration(seconds: 2), start: true)!;
    Object? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                height: 24,
                width: 424,
                child: AbLoopTrack(
                  loop: loop,
                  total: const Duration(seconds: 10),
                ),
              ),
              PopupMenuButton<Object>(
                onSelected: (value) => selected = value,
                itemBuilder: (_) => [...playerTools(const VideoView(), loop)],
              ),
            ],
          ),
        ),
      ),
    );
    expect(
      tester.getCenter(find.text('B')).dx - tester.getCenter(find.text('A')).dx,
      closeTo(240, 1),
    );
    await tester.tap(find.byType(PopupMenuButton<Object>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除 A-B 循环'));
    await tester.pumpAndSettle();
    expect(selected, PlayerTool.clear);
  });

  testWidgets('操作设置中的档位、振动与双击项可切换', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          lib,
          initial: SettingsSection.controls,
          onImport: (_) {},
          onDownloads: (_) {},
        ),
      ),
    );
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.byType(DropdownButton<double>));
    await tap(find.text('1.5×').last);
    await tap(find.text('长按与切档振动反馈'));
    await tap(find.text('双击切换全屏'));
    expect(lib.longPressRate, 1.5);
    expect(lib.longPressHaptic, isFalse);
    expect(lib.doubleTapMode, DoubleTapMode.fullscreen);
  });
}

class _Input {
  VideoView view = const VideoView();
  double brightness = 0, volume = 0;
  Offset? preview, holdDelta;
  bool holding = false;
  final ends = <bool>[];
  TapZone? zone;

  Widget surface() => MaterialApp(
    home: PlayerGestureSurface(
      locked: false,
      view: view,
      size: const Size(800, 600),
      onView: (value) => view = value,
      onTap: () {},
      onDoubleTap: (value) => zone = value,
      onHold: () => holding = true,
      onHoldMove: (delta) => holdDelta = delta,
      onHoldEnd: () => holding = false,
      onSeekPreview: (delta) => preview = delta,
      onSeekEnd: ends.add,
      onBrightness: (delta) => brightness += delta,
      onVolume: (delta) => volume += delta,
      child: const SizedBox.expand(),
    ),
  );
}

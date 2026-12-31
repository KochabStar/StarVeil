import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:starveil/catalog.dart' show Binding, Episode;
import 'package:starveil/library.dart';
import 'package:starveil/player.dart';
import 'package:starveil/player_status_bar.dart';
import 'package:starveil/player_system.dart';
import 'package:starveil/settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const android = MethodChannel('app.starveil/system');
  const windows = MethodChannel('app.starveil/window');
  late PlayerSystem system;
  late List<MethodCall> calls;

  Future<void> send(String method, Object value) async {
    await messenger.handlePlatformMessage(
      android.name,
      android.codec.encodeMethodCall(MethodCall(method, value)),
      (_) {},
    );
  }

  setUp(() {
    calls = [];
    system = PlayerSystem(platform: TargetPlatform.android);
    messenger.setMockMethodCallHandler(android, (call) async {
      calls.add(call);
      return true;
    });
  });

  tearDown(() {
    system.dispose();
    messenger.setMockMethodCallHandler(android, null);
    messenger.setMockMethodCallHandler(windows, null);
  });

  test('电池电量、充电状态与无电池设备', () async {
    for (final charging in [false, true]) {
      messenger.setMockMethodCallHandler(android, (call) async {
        expect(call.method, 'getBatteryStatus');
        return {'hasBattery': true, 'level': 68, 'charging': charging};
      });
      expect(await system.getBatteryStatus(), (
        hasBattery: true,
        level: 68,
        charging: charging,
      ));
    }
    messenger.setMockMethodCallHandler(
      android,
      (_) async => {'hasBattery': false, 'level': 0, 'charging': false},
    );
    expect(await system.getBatteryStatus(), noBattery);
  });

  test('电量异常、无效数据和缺少通道都安全降级', () async {
    for (final value in [-1, 255, null, '29']) {
      messenger.setMockMethodCallHandler(
        android,
        (_) async => {'hasBattery': true, 'level': value, 'charging': true},
      );
      expect(await system.getBatteryStatus(), noBattery);
    }
    messenger.setMockMethodCallHandler(
      android,
      (_) async => throw PlatformException(code: 'unavailable'),
    );
    expect(await system.getBatteryStatus(), noBattery);
    messenger.setMockMethodCallHandler(android, null);
    expect(await system.getBatteryStatus(), noBattery);
    expect(await system.enterPictureInPicture(), isFalse);
    expect(system.pipActive, isFalse);
  });

  test('画中画进入与退出事件，切后台时区分听音开关和请求中的画中画', () async {
    bool allowed({bool audio = false}) =>
        system.canPlay(foreground: false, backgroundAudio: audio);
    expect(allowed(), isFalse);
    expect(allowed(audio: true), isTrue);
    expect(system.canPlay(foreground: true, backgroundAudio: false), isTrue);
    final events = expectLater(system.pipStream, emitsInOrder([true, false]));
    final entering = system.enterPictureInPicture(width: 1080, height: 1920);
    expect(allowed(), isTrue);
    expect(await entering, isTrue);
    expect(calls.single.method, 'enterPictureInPicture');
    expect(calls.single.arguments, {'width': 1080, 'height': 1920});
    await send('onPipChanged', true);
    expect(allowed(), isTrue);
    await send('onPipChanged', false);
    expect(allowed(), isFalse);
    await events;
  });

  test('画中画回调优先于延迟的方法返回，进入被拒时恢复后台暂停', () async {
    final pending = Completer<bool>();
    messenger.setMockMethodCallHandler(android, (_) => pending.future);
    final entering = system.enterPictureInPicture();
    await send('onPipChanged', true);
    await send('onPipChanged', false);
    pending.complete(true);
    await entering;
    expect(system.pipActive, isFalse);
    messenger.setMockMethodCallHandler(android, (_) async => false);
    expect(await system.enterPictureInPicture(), isFalse);
    expect(system.pipActive, isFalse);
  });

  test('Windows 使用窗口通道读电池和常亮，不发起 Android 请求，保留置顶播放', () async {
    final desktop = PlayerSystem(platform: TargetPlatform.windows);
    addTearDown(desktop.dispose);
    messenger.setMockMethodCallHandler(windows, (call) async {
      calls.add(call);
      if (call.method == 'getBatteryStatus') {
        return {'hasBattery': true, 'level': 82, 'charging': false};
      }
      return true;
    });
    expect(await desktop.getBatteryStatus(), (
      hasBattery: true,
      level: 82,
      charging: false,
    ));
    await desktop.setKeepScreenOn(true);
    await desktop.setKeepScreenOn(false);
    expect(await desktop.enterPictureInPicture(), isFalse);
    await desktop.requestAudioFocus();
    await desktop.abandonAudioFocus();
    expect(
      desktop.canPlay(
        foreground: false,
        backgroundAudio: false,
        alwaysOnTop: true,
      ),
      isTrue,
    );
    expect(calls.map((c) => (c.method, c.arguments)), [
      ('getBatteryStatus', null),
      ('setKeepScreenOn', true),
      ('setKeepScreenOn', false),
    ]);
  });

  test('播放状态变更成对申请、释放焦点和常亮，重复事件不重复申请', () async {
    final playback = PlaybackSession(system, pause: fail, setVolume: (_) {});
    playback.setPlaying(true);
    playback.setPlaying(true);
    playback.setPlaying(false);
    playback.setPlaying(false);
    await pumpEventQueue();
    expect(calls.map((c) => (c.method, c.arguments)), [
      ('setKeepScreenOn', true),
      ('requestAudioFocus', null),
      ('setKeepScreenOn', false),
      ('abandonAudioFocus', null),
    ]);
  });

  test('焦点请求被拒时暂停，旧播放会话的迟到回复不会误暂停', () async {
    final pending = Completer<bool>();
    final messages = <String>[];
    final playback = PlaybackSession(
      system,
      pause: messages.add,
      setVolume: (_) {},
    );
    messenger.setMockMethodCallHandler(
      android,
      (call) async =>
          call.method == 'requestAudioFocus' ? await pending.future : true,
    );
    playback.setPlaying(true);
    playback.setPlaying(false);
    pending.complete(false);
    await pumpEventQueue();
    expect(messages, isEmpty);
    playback.setPlaying(true);
    await pumpEventQueue();
    expect(messages.single, contains('音频焦点'));
    playback.setPlaying(false);
  });

  test('音频中断事件按序分发并忽略未知事件', () async {
    final events = expectLater(
      system.audioInterruptionStream,
      emitsInOrder(AudioInterruption.values),
    );
    await send('onAudioInterruption', 'unknown');
    await send('onAudioInterruption', false);
    for (final event in ['noisy', 'loss', 'lossTransient', 'duck', 'gain']) {
      await send('onAudioInterruption', event);
    }
    await events;
  });

  test('耳机断开尊重开关，永久或临时焦点丢失均提示暂停', () {
    final messages = <String>[];
    final playback = PlaybackSession(
      system,
      pause: messages.add,
      setVolume: (_) {},
    );
    playback.interrupt(AudioInterruption.loss, pauseOnDisconnect: true);
    playback.setPlaying(true);
    playback.interrupt(AudioInterruption.noisy, pauseOnDisconnect: false);
    expect(messages, isEmpty);
    playback.interrupt(AudioInterruption.noisy, pauseOnDisconnect: true);
    expect(messages.single, contains('耳机'));
    playback.interrupt(AudioInterruption.loss, pauseOnDisconnect: false);
    playback.interrupt(
      AudioInterruption.lossTransient,
      pauseOnDisconnect: false,
    );
    expect(messages.skip(1), [contains('焦点'), contains('焦点')]);
    playback.setPlaying(false);
  });

  test('重复 duck 只降到原音量的 30%，gain 和暂停都能恢复，静音保持为零', () {
    final volumes = <double>[];
    final playback =
        PlaybackSession(system, pause: fail, setVolume: volumes.add)
          ..preferredVolume = 80
          ..setPlaying(true);
    void interrupt(AudioInterruption event) =>
        playback.interrupt(event, pauseOnDisconnect: true);
    interrupt(AudioInterruption.duck);
    interrupt(AudioInterruption.duck);
    expect(playback.preferredVolume, 80);
    expect(volumes, [24]);
    interrupt(AudioInterruption.gain);
    expect(volumes, [24, 80]);
    interrupt(AudioInterruption.duck);
    playback.preferredVolume = 50;
    expect(playback.outputVolume, 15);
    playback.setPlaying(false);
    expect(volumes.last, 50);
    playback.preferredVolume = 0;
    playback.setPlaying(true);
    interrupt(AudioInterruption.duck);
    interrupt(AudioInterruption.gain);
    expect(volumes.skip(4), [0, 0]);
    playback.setPlaying(false);
  });

  test('网速格式化处理单位边界和异常值', () {
    for (final speed in [0, -1, double.nan, double.infinity]) {
      expect(formatCacheSpeed(speed), '0 KB/s');
    }
    expect(formatCacheSpeed(1024), '1 KB/s');
    expect(formatCacheSpeed(512 * 1024), '512 KB/s');
    expect(formatCacheSpeed(1024 * 1024), '1.0 MB/s');
    expect(formatCacheSpeed(1.5 * 1024 * 1024), '1.5 MB/s');
  });

  test('自动选择视频方向，手动锁定优先，未知比例和系统模式清除限制', () {
    const landscape = [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ];
    const portrait = [DeviceOrientation.portraitUp];
    expect(
      playerOrientations(OrientationMode.auto, aspectRatio: 16 / 9),
      landscape,
    );
    expect(
      playerOrientations(OrientationMode.auto, aspectRatio: 9 / 16),
      portrait,
    );
    expect(
      playerOrientations(OrientationMode.portrait, aspectRatio: 2),
      portrait,
    );
    expect(
      playerOrientations(OrientationMode.landscape, aspectRatio: 0.5),
      landscape,
    );
    expect(playerOrientations(OrientationMode.auto), isEmpty);
    expect(
      playerOrientations(OrientationMode.auto, aspectRatio: double.nan),
      isEmpty,
    );
    expect(playerOrientations(OrientationMode.system, aspectRatio: 2), isEmpty);
  });

  test('SystemChrome 收到横屏双方向、竖屏与还原系统指令', () async {
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await system.setOrientationMode(OrientationMode.auto, aspectRatio: 2);
    await system.setOrientationMode(OrientationMode.portrait);
    await system.setOrientationMode(OrientationMode.system);
    expect(
      calls.map((c) => c.method),
      everyElement('SystemChrome.setPreferredOrientations'),
    );
    expect(calls.map((c) => c.arguments), [
      ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'],
      ['DeviceOrientation.portraitUp'],
      [],
    ]);
  });

  testWidgets('画中画回调收起播放器上下栏和选集面板，退出页面还原默认方向', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final orientations = <Object?>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        orientations.add(call.arguments);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    // 空线路不初始化解码器，仍可验证整个播放页的布局与生命周期。
    final episode = Episode(Binding.local('demo.mp4', '测试影片'), []);
    await tester.pumpWidget(
      MaterialApp(home: PlayerPage(lib, episode, system: system)),
    );
    expect(find.text('选集'), findsOneWidget);
    expect(find.byTooltip('全屏'), findsOneWidget);
    await send('onPipChanged', true);
    await tester.pumpAndSettle();
    expect(find.text('选集'), findsNothing);
    expect(find.byTooltip('全屏'), findsNothing);
    expect(find.byTooltip('更多选项'), findsNothing);
    await send('onPipChanged', false);
    await tester.pumpAndSettle();
    expect(find.text('选集'), findsOneWidget);
    await tester.tap(find.byTooltip('全屏'));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerStatusBar), findsOneWidget);
    await tester.tap(find.byTooltip('屏幕方向'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('锁定竖屏'));
    await tester.pumpAndSettle();
    expect(orientations.last, ['DeviceOrientation.portraitUp']);
    await send('onPipChanged', true);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerStatusBar), findsNothing);
    await send('onPipChanged', false);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerStatusBar), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(orientations.last, isEmpty);
  });

  testWidgets('全屏状态栏按秒更新网速，离开后停止轮询', (tester) async {
    var reads = 0;
    messenger.setMockMethodCallHandler(android, (call) async {
      calls.add(call);
      return {'hasBattery': true, 'level': 63, 'charging': true};
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerStatusBar(
            system: system,
            readSpeed: () async => (++reads * 1024).toString(),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining(RegExp('[0-9]{2}:[0-9]{2}')), findsOneWidget);
    expect(find.text('63%'), findsOneWidget);
    expect(find.byIcon(Icons.battery_charging_full_rounded), findsOneWidget);
    expect(find.text('1 KB/s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('2 KB/s'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 31));
    expect(reads, 2);
    expect(calls.single.method, 'getBatteryStatus');
  });

  testWidgets('无电池和本地非缓冲播放只显示时间，屏幕方向可选', (tester) async {
    OrientationMode? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              PlayerStatusBar(system: system),
              OrientationButton(
                mode: OrientationMode.auto,
                onSelected: (mode) => selected = mode,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('%'), findsNothing);
    expect(find.textContaining('B/s'), findsNothing);
    await tester.tap(find.byTooltip('屏幕方向'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('锁定竖屏'));
    await tester.pumpAndSettle();
    expect(selected, OrientationMode.portrait);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('后台听音和耳机断开偏好仅写 device，无痕修改不影响重启恢复', () {
    final db = sqlite3.openInMemory();
    final lib = Library(db);
    expect(lib.backgroundAudio, isFalse);
    expect(lib.pauseOnHeadphoneDisconnect, isTrue);
    lib.setBackgroundAudio(true);
    lib.setPauseOnHeadphoneDisconnect(false);
    expect(
      db
          .select('SELECT category,id FROM library')
          .map((row) => (row['category'], row['id'])),
      unorderedEquals([
        ('device', 'backgroundAudio'),
        ('device', 'pauseOnHeadphoneDisconnect'),
      ]),
    );
    lib.privacy(true);
    lib.setBackgroundAudio(false);
    lib.setPauseOnHeadphoneDisconnect(true);
    expect(lib.backgroundAudio, isFalse);
    expect(lib.pauseOnHeadphoneDisconnect, isTrue);
    final restored = Library(db);
    addTearDown(restored.dispose);
    expect(restored.backgroundAudio, isTrue);
    expect(restored.pauseOnHeadphoneDisconnect, isFalse);
  });

  testWidgets('播放设置中的后台听音和断开暂停开关可切换和重置', (tester) async {
    final lib = Library(sqlite3.openInMemory());
    addTearDown(lib.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          lib,
          initial: SettingsSection.player,
          onImport: (_) {},
          onDownloads: (_) {},
        ),
      ),
    );
    Future<void> tap(String text) async {
      final finder = find.text(text);
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap('后台听音');
    await tap('耳机断开自动暂停');
    expect(lib.backgroundAudio, isTrue);
    expect(lib.pauseOnHeadphoneDisconnect, isFalse);
    await tap('恢复默认播放设置');
    await tap('恢复');
    expect(lib.backgroundAudio, isFalse);
    expect(lib.pauseOnHeadphoneDisconnect, isTrue);
  });
}

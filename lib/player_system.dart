import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum AudioInterruption { noisy, loss, lossTransient, duck, gain }

enum OrientationMode { auto, landscape, portrait, system }

typedef BatteryStatus = ({bool hasBattery, int level, bool charging});
const noBattery = (hasBattery: false, level: 0, charging: false);

List<DeviceOrientation> playerOrientations(
  OrientationMode mode, {
  double? aspectRatio,
}) {
  if (mode == OrientationMode.auto) {
    if (aspectRatio == null || !aspectRatio.isFinite || aspectRatio <= 0) {
      return const [];
    }
    mode = aspectRatio >= 1
        ? OrientationMode.landscape
        : OrientationMode.portrait;
  }
  return switch (mode) {
    OrientationMode.landscape => const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ],
    OrientationMode.portrait => const [DeviceOrientation.portraitUp],
    _ => const [],
  };
}

String formatCacheSpeed(num bytesPerSecond) {
  if (!bytesPerSecond.isFinite || bytesPerSecond <= 0) return '0 KB/s';
  final kb = bytesPerSecond / 1024;
  return kb < 1024
      ? '${kb.round()} KB/s'
      : '${(kb / 1024).toStringAsFixed(1)} MB/s';
}

class PlayerSystem {
  PlayerSystem({TargetPlatform? platform, MethodChannel? channel})
    : _platform = platform ?? defaultTargetPlatform {
    _channel =
        channel ??
        (_platform == TargetPlatform.windows
            ? const MethodChannel('app.starveil/window')
            : const MethodChannel('app.starveil/system'));
    // Windows 反向通道由 window_frame.dart 处理，不能覆盖最大化事件。
    if (isAndroid) _channel.setMethodCallHandler(_handleEvent);
  }

  static final shared = PlayerSystem();
  final TargetPlatform _platform;
  late final MethodChannel _channel;
  bool get isAndroid => _platform == TargetPlatform.android;
  bool get managesScreen => isAndroid || _platform == TargetPlatform.windows;
  final _pip = StreamController<bool>.broadcast();
  final _audio = StreamController<AudioInterruption>.broadcast();
  Stream<bool> get pipStream => _pip.stream;
  Stream<AudioInterruption> get audioInterruptionStream => _audio.stream;

  bool _entering = false, _inPip = false;
  // Android 可能先通知应用进入后台，再返回画中画请求结果。
  bool get pipActive => _entering || _inPip;

  bool canPlay({
    required bool foreground,
    required bool backgroundAudio,
    bool alwaysOnTop = false,
  }) =>
      foreground ||
      backgroundAudio ||
      pipActive ||
      (_platform == TargetPlatform.windows && alwaysOnTop);

  Future<void> _handleEvent(MethodCall call) async {
    final value = call.arguments;
    if (call.method == 'onPipChanged' && value is bool) {
      _entering = false;
      _inPip = value;
      _pip.add(value);
    } else if (call.method == 'onAudioInterruption' && value is String) {
      final event = AudioInterruption.values
          .where((e) => e.name == value)
          .firstOrNull;
      if (event != null) _audio.add(event);
    }
  }

  Future<Object?> _invoke(String method, [Object? arguments]) async {
    if (!managesScreen) return null;
    try {
      return await _channel.invokeMethod<Object>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> enterPictureInPicture({int width = 16, int height = 9}) async {
    if (!isAndroid || pipActive) return _inPip;
    _entering = true;
    final result = await _invoke('enterPictureInPicture', {
      'width': width,
      'height': height,
    });
    // 原生回调可能早于方法返回，包括用户已退出画中画的情况。
    if (_entering) {
      _entering = false;
      _inPip = result == true;
    }
    return result == true;
  }

  Future<bool> requestAudioFocus() async =>
      !isAndroid || await _invoke('requestAudioFocus') == true;

  Future<void> abandonAudioFocus() async {
    if (isAndroid) await _invoke('abandonAudioFocus');
  }

  Future<BatteryStatus> getBatteryStatus() async {
    final result = await _invoke('getBatteryStatus');
    if (result
        case {'hasBattery': true, 'level': int level, 'charging': bool charging}
        when level >= 0 && level <= 100) {
      return (hasBattery: true, level: level, charging: charging);
    }
    return noBattery;
  }

  Future<void> setKeepScreenOn(bool enabled) async {
    await _invoke('setKeepScreenOn', enabled);
  }

  Future<void> setScreenBrightness(double value) async {
    if (isAndroid) await _invoke('setScreenBrightness', {'value': value});
  }

  Future<void> setOrientationMode(
    OrientationMode mode, {
    double? aspectRatio,
  }) async {
    if (!isAndroid) return;
    try {
      await SystemChrome.setPreferredOrientations(
        playerOrientations(mode, aspectRatio: aspectRatio),
      );
    } on PlatformException {
      // 多窗口模式下系统可能拒绝锁定方向。
    }
  }

  void dispose() {
    if (isAndroid) _channel.setMethodCallHandler(null);
    _pip.close();
    _audio.close();
  }
}

/// 按播放状态管理焦点和屏幕。降音只作用于输出，保留用户调节的音量。
class PlaybackSession {
  PlaybackSession(this.system, {required this.pause, required this.setVolume});

  final PlayerSystem system;
  final ValueChanged<String> pause;
  final ValueChanged<double> setVolume;
  bool _playing = false, _ducked = false;
  int _generation = 0;
  double preferredVolume = 100;
  double get outputVolume => _ducked ? preferredVolume * 0.3 : preferredVolume;

  void setPlaying(bool playing) {
    if (_playing == playing) return;
    _playing = playing;
    final generation = ++_generation;
    unawaited(system.setKeepScreenOn(playing));
    if (playing) {
      unawaited(
        system.requestAudioFocus().then((granted) {
          if (!granted && generation == _generation) pause('无法获得音频焦点，已暂停播放');
        }),
      );
    } else {
      unawaited(system.abandonAudioFocus());
      _duck(false);
    }
  }

  void _duck(bool enabled) {
    if (enabled == _ducked) return;
    _ducked = enabled;
    setVolume(outputVolume);
  }

  void interrupt(AudioInterruption event, {required bool pauseOnDisconnect}) {
    if (!_playing) return;
    switch (event) {
      case AudioInterruption.noisy:
        if (pauseOnDisconnect) pause('耳机已断开，已暂停播放');
      case AudioInterruption.loss:
      case AudioInterruption.lossTransient:
        pause('音频焦点被占用，已暂停播放');
      case AudioInterruption.duck:
        _duck(true);
      case AudioInterruption.gain:
        _duck(false);
    }
  }
}

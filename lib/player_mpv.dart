import 'package:media_kit/media_kit.dart';

Future<T?> _withNative<T>(
  Player player,
  Future<T> Function(NativePlayer) action,
) async {
  try {
    final native = player.platform;
    if (native is NativePlayer && !native.disposed) return await action(native);
  } catch (_) {
    // 切换线路或释放播放器时，原生句柄可能已失效。
  }
  return null;
}

Future<String?> readMpvProperty(Player player, String name) =>
    _withNative(player, (native) => native.getProperty(name));

Future<bool> writeMpvProperty(Player player, String name, String value) async =>
    await _withNative(player, (native) async {
      await native.setProperty(name, value);
      return true;
    }) ??
    false;

Future<bool> mpvCommand(Player player, List<String> args) async =>
    await _withNative(player, (native) async {
      await native.command(args);
      return true;
    }) ??
    false;

Future<bool> stepFrame(Player player, {required bool forward}) =>
    mpvCommand(player, [forward ? 'frame-step' : 'frame-back-step']);

String _point(Duration? value) => value == null
    ? 'no'
    : (value.inMicroseconds / Duration.microsecondsPerSecond).toStringAsFixed(
        6,
      );

Future<bool> setAbLoopA(Player player, Duration? value) =>
    writeMpvProperty(player, 'ab-loop-a', _point(value));

Future<bool> setAbLoopB(Player player, Duration? value) =>
    writeMpvProperty(player, 'ab-loop-b', _point(value));

Future<bool> clearAbLoop(Player player) => const AbLoop().apply(player);

class AbLoop {
  const AbLoop() : a = null, b = null;
  const AbLoop._(this.a, this.b);

  final Duration? a, b;
  bool get active => a != null && b != null;
  bool get empty => a == null && b == null;

  AbLoop? mark(Duration time, {required bool start}) {
    final first = start ? time : a;
    final last = start ? b : time;
    if (first == last) return null;
    if (first != null && last != null && first > last) {
      return AbLoop._(last, first);
    }
    return AbLoop._(first, last);
  }

  Future<bool> apply(Player player) async {
    final results = await Future.wait([
      setAbLoopA(player, a),
      setAbLoopB(player, b),
    ]);
    return results.every((ok) => ok);
  }
}

Future<bool> _writeAll(Player player, Map<String, String> properties) async {
  final results = await Future.wait([
    for (final entry in properties.entries)
      writeMpvProperty(player, entry.key, entry.value),
  ]);
  return results.every((ok) => ok);
}

class SubtitleStyle {
  const SubtitleStyle({
    this.delaySec = 0,
    this.scale = 1,
    this.pos = 100,
    this.color = '#FFFFFF',
    this.borderSize = 3,
    this.secondarySid = 'no',
  });
  final double delaySec, scale, pos, borderSize;
  final String color, secondarySid;

  SubtitleStyle copyWith({
    double? delaySec,
    double? scale,
    double? pos,
    String? color,
    double? borderSize,
    String? secondarySid,
  }) => SubtitleStyle(
    delaySec: delaySec ?? this.delaySec,
    scale: scale ?? this.scale,
    pos: pos ?? this.pos,
    color: color ?? this.color,
    borderSize: borderSize ?? this.borderSize,
    secondarySid: secondarySid ?? this.secondarySid,
  );
}

Future<bool> applySubtitleStyle(Player player, SubtitleStyle style) =>
    _writeAll(player, {
      'sub-delay': style.delaySec.clamp(-10.0, 10.0).toStringAsFixed(1),
      'sub-scale': style.scale.clamp(.6, 2.0).toStringAsFixed(1),
      'sub-pos': style.pos.clamp(0, 100).round().toString(),
      'sub-color': RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(style.color)
          ? style.color
          : '#FFFFFF',
      'sub-border-size': style.borderSize.clamp(0.0, 6.0).toStringAsFixed(1),
      'secondary-sid': RegExp(r'^[1-9]\d*$').hasMatch(style.secondarySid)
          ? style.secondarySid
          : 'no',
    });

// 用新增轨道的实际 ID，避免假设字幕编号连续或把 URI 传给 secondary-sid。
Future<String?> addSecondarySubtitle(
  Player player,
  String path,
  String language,
) async {
  final index = int.tryParse(
    await readMpvProperty(player, 'track-list/count') ?? '',
  );
  if (index == null) return null;
  final primary = await readMpvProperty(player, 'sid');
  if (!await mpvCommand(player, ['sub-add', path, 'auto', '在线副字幕', language])) {
    return null;
  }
  if (await readMpvProperty(player, 'track-list/$index/type') != 'sub') {
    return null;
  }
  final id = await readMpvProperty(player, 'track-list/$index/id');
  if (id == null || int.tryParse(id) == null) return null;
  if (primary != null &&
      primary.isNotEmpty &&
      await readMpvProperty(player, 'sid') != primary) {
    await writeMpvProperty(player, 'sid', primary);
  }
  if (!await writeMpvProperty(player, 'secondary-sid', id)) return null;
  return await readMpvProperty(player, 'secondary-sid') == id ? id : null;
}

enum AudioEnhanceMode {
  off('关闭', ''),
  night('夜间均衡', 'lavfi=[dynaudnorm]'),
  vocal('人声增强', 'lavfi=[highpass=f=200,lowpass=f=3000,dynaudnorm]');

  const AudioEnhanceMode(this.label, this.filter);
  final String label, filter;
}

Future<bool> enableVolumeBoost(Player player) async {
  if (!await writeMpvProperty(player, 'volume-max', '200')) return false;
  return double.tryParse(await readMpvProperty(player, 'volume-max') ?? '') ==
      200;
}

Future<bool> setAudioDelay(Player player, double seconds) => writeMpvProperty(
  player,
  'audio-delay',
  seconds.clamp(-2.0, 2.0).toStringAsFixed(2),
);

Future<bool> setAudioEnhance(Player player, AudioEnhanceMode mode) async {
  // media_kit 的 setProperty 会忽略部分原生错误码，读回滤镜确认。
  final written = await writeMpvProperty(player, 'af', mode.filter);
  final filters = written ? await readMpvProperty(player, 'af') : null;
  if (mode == AudioEnhanceMode.off) return filters == '';
  final active =
      filters != null &&
      filters.contains('dynaudnorm') &&
      filters.contains('highpass') == (mode == AudioEnhanceMode.vocal);
  if (!active) await writeMpvProperty(player, 'af', '');
  return active;
}

class VideoColor {
  const VideoColor({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.gamma = 0,
  });
  final int brightness, contrast, saturation, gamma;
  VideoColor copyWith({
    int? brightness,
    int? contrast,
    int? saturation,
    int? gamma,
  }) => VideoColor(
    brightness: brightness ?? this.brightness,
    contrast: contrast ?? this.contrast,
    saturation: saturation ?? this.saturation,
    gamma: gamma ?? this.gamma,
  );
}

enum VideoColorPreset {
  normal('默认', VideoColor()),
  brightShadow('暗部提亮', VideoColor(brightness: 6, gamma: 16, contrast: 3)),
  warmEyeCare('柔和护眼', VideoColor(contrast: -8, saturation: -12, gamma: 4));

  const VideoColorPreset(this.label, this.color);
  final String label;
  final VideoColor color;
}

Future<bool> applyVideoColor(Player player, VideoColor color) =>
    _writeAll(player, {
      'brightness': color.brightness.clamp(-50, 50).toString(),
      'contrast': color.contrast.clamp(-50, 50).toString(),
      'saturation': color.saturation.clamp(-50, 50).toString(),
      'gamma': color.gamma.clamp(-50, 50).toString(),
    });

class PlayerStats {
  const PlayerStats({
    this.videoCodec,
    this.videoBitrate,
    this.fps,
    this.droppedFrames,
    this.hwdec,
    this.cacheSpeed,
    this.audioCodec,
    this.channels,
  });
  final String? videoCodec, hwdec, audioCodec;
  final double? videoBitrate, fps, cacheSpeed;
  final int? droppedFrames, channels;
}

Future<PlayerStats> readPlayerStats(Player player) async {
  Future<String?> read(String key) async {
    final value = (await readMpvProperty(player, key))?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  Future<double?> number(String key) async {
    final n = double.tryParse(await read(key) ?? '');
    return n != null && n.isFinite && n >= 0 ? n : null;
  }

  return PlayerStats(
    videoCodec: await read('video-codec'),
    videoBitrate: await number('video-bitrate'),
    fps: await number('estimated-vf-fps'),
    droppedFrames: (await number('frame-drop-count'))?.toInt(),
    hwdec: await read('hwdec-current'),
    cacheSpeed: await number('cache-speed'),
    audioCodec: await read('audio-codec-name'),
    channels: (await number('audio-params/channel-count'))?.toInt(),
  );
}

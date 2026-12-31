import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'catalog.dart';

class PlaybackOptions {
  const PlaybackOptions({
    this.intro = 0,
    this.outro = 0,
    this.autoplay = false,
    this.preload = false,
    this.autoSkipIntro = true,
    this.rate,
    this.audioLang,
    this.subtitleLang,
  });
  final int intro, outro;
  final bool autoplay, preload, autoSkipIntro;
  final double? rate;
  final String? audioLang, subtitleLang;
  factory PlaybackOptions.fromJson(Json row) => PlaybackOptions(
    intro: row['intro'],
    outro: row['outro'],
    autoplay: row['autoplay'],
    preload: row['preload'],
    autoSkipIntro: row['autoSkipIntro'] != false,
    rate: switch (row['rate']) {
      num v when v >= .5 && v <= 3 => v.toDouble(),
      _ => null,
    },
    audioLang: trackLanguage(row['audioLang']),
    subtitleLang: trackLanguage(row['subtitleLang']),
  );
  PlaybackOptions withBehavior({
    int? intro,
    int? outro,
    bool? autoplay,
    bool? preload,
    bool? autoSkipIntro,
    double? rate,
    String? audioLang,
    String? subtitleLang,
  }) => PlaybackOptions(
    intro: intro ?? this.intro,
    outro: outro ?? this.outro,
    autoplay: autoplay ?? this.autoplay,
    preload: preload ?? this.preload,
    autoSkipIntro: autoSkipIntro ?? this.autoSkipIntro,
    rate: rate ?? this.rate,
    audioLang: trackLanguage(audioLang ?? this.audioLang),
    subtitleLang: trackLanguage(subtitleLang ?? this.subtitleLang),
  );

  Json get data => {
    'intro': intro,
    'outro': outro,
    'autoplay': autoplay,
    'preload': preload,
    // 保留旧备份的键顺序和默认值编码。
    if (!autoSkipIntro) 'autoSkipIntro': false,
    if (rate != null) 'rate': rate,
    if (audioLang?.isNotEmpty == true) 'audioLang': audioLang,
    if (subtitleLang?.isNotEmpty == true) 'subtitleLang': subtitleLang,
  };
  bool valid(Duration length) => length.inSeconds > intro + outro + 1;
  Duration opening(Duration from, Duration length) =>
      autoSkipIntro && from == Duration.zero && intro > 0 && valid(length)
      ? Duration(seconds: intro)
      : from;
  bool nearEnd(Duration position, Duration total) =>
      valid(total) && position >= total - Duration(seconds: outro + 30);
  bool atCredits(Duration position, Duration total) =>
      outro > 0 && valid(total) && position >= total - Duration(seconds: outro);
  // 先显示五秒手动跳过入口，再沿用原来的自动跳片尾行为。
  bool shouldSkipCredits(Duration position, Duration total) =>
      atCredits(position, total) &&
      position >= total - Duration(seconds: outro) + const Duration(seconds: 5);
  bool offerIntro(Duration position, Duration total) =>
      intro > 0 &&
      valid(total) &&
      position >= Duration.zero &&
      position.inSeconds < intro;
}

// 仅记忆语言标记，避免把外挂路径或轨道标题带入作品备份。
String? trackLanguage(Object? value) {
  if (value is! String ||
      !RegExp(r'^[a-zA-Z]{2,3}(?:[-_][a-zA-Z0-9]{2,8}){0,3}$')
          .hasMatch(value) ||
      value.toLowerCase() == 'und') {
    return null;
  }
  return value;
}

T? preferredTrack<T>(
  Iterable<T> tracks,
  String? preference,
  String? Function(T) language,
) {
  if (preference == null || preference.isEmpty) return null;
  String tag(String? s) => (s ?? '').toLowerCase().replaceAll('_', '-');
  String base(String s) => switch (s.split('-').first) {
    'zho' || 'chi' || 'chs' || 'cht' => 'zh',
    'jpn' || 'jp' => 'ja',
    'eng' => 'en',
    'kor' => 'ko',
    final other => other,
  };
  final target = tag(preference);
  T? fallback;
  for (final track in tracks) {
    final current = tag(language(track));
    if (current == target) return track;
    if (base(current) == base(target)) fallback ??= track;
  }
  return fallback;
}

enum SleepTimerMode { off, afterEpisode, minutes }

class SleepTimer {
  const SleepTimer.off() : mode = SleepTimerMode.off, deadline = null;
  const SleepTimer.afterEpisode()
    : mode = SleepTimerMode.afterEpisode,
      deadline = null;
  SleepTimer.minutes(int minutes, {DateTime? now})
    : mode = SleepTimerMode.minutes,
      deadline = (now ?? DateTime.now()).add(Duration(minutes: minutes));
  final SleepTimerMode mode;
  final DateTime? deadline;
  Duration remaining(DateTime now) => deadline?.isAfter(now) == true
      ? deadline!.difference(now)
      : Duration.zero;
  bool shouldStop(DateTime now, {bool finished = false}) => switch (mode) {
    SleepTimerMode.off => false,
    SleepTimerMode.afterEpisode => finished,
    SleepTimerMode.minutes => remaining(now) == Duration.zero,
  };
}

const playbackRates = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0];

double stepPlaybackRate(double current, int direction) {
  var nearest = 0;
  var bestDiff = (playbackRates[0] - current).abs();
  for (var i = 1; i < playbackRates.length; i++) {
    final diff = (playbackRates[i] - current).abs();
    if (diff < bestDiff) {
      bestDiff = diff;
      nearest = i;
    }
  }
  final target = (nearest + direction).clamp(0, playbackRates.length - 1);
  return playbackRates[target];
}

String formatPlaybackRate(double rate) {
  if (rate == rate.roundToDouble()) return '${rate.toStringAsFixed(1)}×';
  final text = rate.toStringAsFixed(2);
  return '${text.endsWith('0') ? text.substring(0, text.length - 1) : text}×';
}

Episode? adjacent(Episode episode, List<Episode> list, {int offset = 1}) => list
    .where(
      (e) =>
          e.info.group == episode.info.group &&
          e.info.number == episode.info.number + offset &&
          e.lines.isNotEmpty,
    )
    .firstOrNull;

Future<PlaybackOptions?> editPlayback(
  BuildContext context,
  PlaybackOptions initial, {
  bool defaults = false,
  Duration? currentPosition,
  Duration? totalDuration,
}) {
  int intro = initial.intro, outro = initial.outro;
  bool automatic = initial.autoSkipIntro;
  bool autoplay = initial.autoplay, preload = initial.preload;
  return showDialog<PlaybackOptions>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(defaults ? '跳过片头片尾' : '本季播放设置'),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                defaults
                    ? '对未单独设置的季度生效。设为 0 即关闭跳过。'
                    : '按当前作品、季度与分集类型保存。设为 0 即关闭。',
              ),
              const SizedBox(height: 16),
              Text('跳过片头 · $intro 秒'),
              Slider(
                value: intro.toDouble(),
                min: 0,
                max: 240,
                divisions: 240,
                onChanged: (v) => update(() => intro = v.round()),
              ),
              if (currentPosition != null)
                TextButton.icon(
                  onPressed: () => update(
                    () => intro = currentPosition.inSeconds.clamp(0, 240),
                  ),
                  icon: const Icon(Icons.flag_outlined),
                  label: const Text('设为片头结束'),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('自动跳过片头'),
                subtitle: const Text('关闭后可在播放时手动跳过'),
                value: automatic,
                onChanged: (v) => update(() => automatic = v),
              ),
              Text('跳过片尾 · $outro 秒'),
              Slider(
                value: outro.toDouble(),
                min: 0,
                max: 240,
                divisions: 240,
                onChanged: (v) => update(() => outro = v.round()),
              ),
              if (currentPosition != null &&
                  totalDuration != null &&
                  totalDuration > Duration.zero)
                TextButton.icon(
                  onPressed: () => update(
                    () => outro = (totalDuration - currentPosition).inSeconds
                        .clamp(0, 240),
                  ),
                  icon: const Icon(Icons.flag_outlined),
                  label: const Text('设为片尾开始'),
                ),
              const Text('片尾可能包含彩蛋。跳过后该集会标为已看。'),
              if (!defaults)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('自动连播'),
                  subtitle: const Text('仅播放同组相邻的下一集'),
                  value: autoplay,
                  onChanged: (v) => update(() => autoplay = v),
                ),
              if (!defaults)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('预加载下一集'),
                  subtitle: const Text('片尾前 30 秒准备下一集，可能消耗流量'),
                  value: preload,
                  onChanged: (v) => update(() => preload = v),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              c,
              initial.withBehavior(
                autoSkipIntro: automatic,
                intro: intro,
                outro: outro,
                autoplay: autoplay,
                preload: preload,
              ),
            ),
            child: const Text('应用'),
          ),
        ],
      ),
    ),
  );
}

// 解码与渲染分开控制，使用软件解码时依然允许 GPU 运行着色器。
VideoController videoController(
  Player player, {
  required bool hardwareDecode,
}) => VideoController(
  player,
  configuration: VideoControllerConfiguration(
    hwdec: hardwareDecode ? null : 'no',
  ),
);

Future<void> _setMpvProperty(
  NativePlayer native,
  String name,
  String value,
) async {
  try {
    await native.setProperty(name, value);
  } catch (_) {
    // 部分平台或测试环境可能不支持该 mpv 属性。
  }
}

/// 为在线流配置缓冲与断线重连，并为 HLS 放宽分片扩展名限制。
Future<void> configurePlayerCache(
  Player player, {
  required bool isOnline,
  required bool isHls,
}) async {
  final platform = player.platform;
  if (platform is! NativePlayer) return;
  try {
    await platform.waitForPlayerInitialization;
  } catch (_) {
    return;
  }
  if (isOnline) {
    await _setMpvProperty(platform, 'cache', 'yes');
    await _setMpvProperty(platform, 'demuxer-max-bytes', '67108864');
    await _setMpvProperty(platform, 'demuxer-max-back-bytes', '33554432');
    await _setMpvProperty(platform, 'demuxer-readahead-secs', '30');
    await _setMpvProperty(
      platform,
      'stream-lavf-o',
      'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5',
    );
  }
  if (isHls) {
    await _setMpvProperty(platform, 'demuxer-lavf-format', 'hls');
    await _setMpvProperty(platform, 'demuxer-lavf-o', 'allowed_extensions=ALL');
  }
}

class PreparedVideo {
  PreparedVideo(this.binding, {required this.hardwareDecode})
    : player = Player(configuration: const PlayerConfiguration(libass: true));
  final bool hardwareDecode;
  final Binding binding;
  final Player player;
  late final VideoController video = videoController(
    player,
    hardwareDecode: hardwareDecode,
  );
  String? mediaUrl;
  bool loaded = false, disposed = false;
  Future<void> prepare(Future<String> Function(Binding) address) async {
    final url = await address(binding);
    if (disposed) return;
    mediaUrl = url;
    video;
    await configurePlayerCache(
      player,
      isOnline: !binding.local && !binding.offline,
      isHls: url.toLowerCase().contains('.m3u8'),
    );
    if (disposed) return;
    await player.open(Media(url), play: false);
    if (disposed) return;
    if (player.state.duration == Duration.zero) {
      await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 10));
    }
    loaded = !disposed;
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    await player.dispose();
  }
}

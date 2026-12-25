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
  });
  final int intro, outro;
  final bool autoplay, preload;
  factory PlaybackOptions.fromJson(Json row) => PlaybackOptions(
    intro: row['intro'],
    outro: row['outro'],
    autoplay: row['autoplay'],
    preload: row['preload'],
  );
  PlaybackOptions withBehavior({bool? autoplay, bool? preload}) =>
      PlaybackOptions(
        intro: intro,
        outro: outro,
        autoplay: autoplay ?? this.autoplay,
        preload: preload ?? this.preload,
      );

  Json get data => {
    'intro': intro,
    'outro': outro,
    'autoplay': autoplay,
    'preload': preload,
  };
  bool valid(Duration length) => length.inSeconds > intro + outro + 1;
  Duration opening(Duration from, Duration length) =>
      from == Duration.zero && intro > 0 && valid(length)
      ? Duration(seconds: intro)
      : from;
  bool nearEnd(Duration position, Duration total) =>
      valid(total) && position >= total - Duration(seconds: outro + 30);
  bool atCredits(Duration position, Duration total) =>
      outro > 0 && valid(total) && position >= total - Duration(seconds: outro);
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
}) {
  int intro = initial.intro, outro = initial.outro;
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
                divisions: 48,
                onChanged: (v) => update(() => intro = v.round()),
              ),
              Text('跳过片尾 · $outro 秒'),
              Slider(
                value: outro.toDouble(),
                min: 0,
                max: 240,
                divisions: 48,
                onChanged: (v) => update(() => outro = v.round()),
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
              PlaybackOptions(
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

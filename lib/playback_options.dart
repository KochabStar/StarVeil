import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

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

Episode? adjacent(Episode episode, List<Episode> list) => list
    .where(
      (e) =>
          e.info.group == episode.info.group &&
          e.info.number == episode.info.number + 1 &&
          e.lines.isNotEmpty,
    )
    .firstOrNull;

Future<PlaybackOptions?> editPlayback(
  BuildContext context,
  PlaybackOptions initial,
) {
  int intro = initial.intro, outro = initial.outro;
  bool autoplay = initial.autoplay, preload = initial.preload;
  return showDialog<PlaybackOptions>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('本季播放设置'),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('按当前作品、季度与分集类型保存。设为 0 即关闭。'),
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
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('自动连播'),
                subtitle: const Text('仅播放同组相邻的下一集'),
                value: autoplay,
                onChanged: (v) => update(() => autoplay = v),
              ),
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

class PreparedVideo {
  PreparedVideo(this.binding) : player = Player();
  final Binding binding;
  final Player player;
  late final VideoController video = VideoController(player);
  bool loaded = false, disposed = false;
  Future<void> prepare(Future<String> Function(Binding) address) async {
    final url = await address(binding);
    if (disposed) return;
    video;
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

class Anime4K {
  static const name = 'Anime4K_Upscale_CNN_x2_S.glsl';
  static Future<bool> set(Player player, bool enabled) async {
    final native = player.platform;
    if (native is! NativePlayer) return false;
    if (!enabled) {
      await native.setProperty('glsl-shaders', '');
      return (await native.getProperty('glsl-shaders')).isEmpty;
    }
    final dir = await getApplicationSupportDirectory();
    final path = File('${dir.path}/$name');
    final data = await rootBundle.load('assets/anime4k/$name');
    if (!await path.exists() || await path.length() != data.lengthInBytes) {
      await dir.create(recursive: true);
      await path.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    }
    if (native.disposed) return false;
    await native.setProperty('glsl-shaders', path.path);
    return (await native.getProperty('glsl-shaders')).contains(name);
  }
}

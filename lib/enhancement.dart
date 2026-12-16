import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

enum UpscaleMode {
  off('关闭', '', '保留播放器原始画面'),
  light('轻量', 'S', '优先流畅，建议手机先试用'),
  balanced('均衡', 'M', '兼顾细节与流畅度'),
  quality('高画质', 'VL', '显卡负载较高，可能增加功耗');

  const UpscaleMode(this.label, this.model, this.description);
  final String label, model, description;
  static UpscaleMode parse(Object? value) =>
      values.where((mode) => mode.name == value).firstOrNull ?? off;

  List<String> get shaders => this == off
      ? const []
      : [
          'Anime4K_Restore_CNN_$model.glsl',
          'Anime4K_Upscale_CNN_x2_$model.glsl',
        ];
}

class Anime4K {
  // Windows 的原生纹理默认为片源尺寸，单纯放大 Flutter 组件不会触发 x2 模型。
  static Size? output(Size source, Size viewport) {
    if (source.isEmpty ||
        viewport.isEmpty ||
        !source.isFinite ||
        !viewport.isFinite) {
      return null;
    }
    final scale = min(
      min(viewport.width / source.width, viewport.height / source.height),
      min(2.0, sqrt(3840 * 2160 / (source.width * source.height))),
    );
    // 与着色器中的 OUTPUT / MAIN > 1.200 条件一致。
    if (scale <= 1.2) return null;
    return Size(
      (source.width * scale).roundToDouble(),
      (source.height * scale).roundToDouble(),
    );
  }

  static Future<List<String>> prepare(
    UpscaleMode mode,
    Directory directory,
  ) async {
    final paths = <String>[];
    for (final name in mode.shaders) {
      final file = File.fromUri(directory.uri.resolve(name));
      final data = await rootBundle.load('assets/anime4k/$name');
      final bytes = Uint8List.sublistView(data);
      if (!await file.exists() ||
          await file.length() != bytes.length ||
          !listEquals(await file.readAsBytes(), bytes)) {
        await file.writeAsBytes(bytes, flush: true);
      }
      paths.add(file.path);
    }
    return paths;
  }

  static Future<void> set(
    Player player,
    UpscaleMode mode, {
    Directory? directory,
  }) async {
    final native = player.platform;
    if (native is! NativePlayer || native.disposed) throw StateError('播放器不可用');
    final paths = mode == UpscaleMode.off
        ? <String>[]
        : await prepare(
            mode,
            directory ?? await getApplicationSupportDirectory(),
          );
    if (native.disposed) return;
    final separator = Platform.isWindows ? ';' : ':';
    if (paths.any((path) => path.contains(separator))) {
      throw StateError('着色器目录不可用');
    }
    final previous = await native.getProperty('glsl-shaders');
    final value = paths.join(separator);
    try {
      await native.setProperty('glsl-shaders', value);
      final actual = await native.getProperty('glsl-shaders');
      // mpv 将路径列表按平台分隔符解析，但读回时统一序列化为逗号。
      if (actual != paths.join(',') && actual != value) {
        throw StateError('着色器列表未生效');
      }
    } catch (_) {
      if (!native.disposed) {
        await native.setProperty(
          'glsl-shaders',
          previous.replaceAll('.glsl,', '.glsl$separator'),
        );
      }
      rethrow;
    }
  }
}

class UpscaleChoices extends StatelessWidget {
  const UpscaleChoices(
    this.selected,
    this.onChanged, {
    super.key,
    this.padding = EdgeInsets.zero,
  });
  final UpscaleMode selected;
  final ValueChanged<UpscaleMode> onChanged;
  final EdgeInsets padding;
  static String get hint => Platform.isAndroid
      ? '开启后先修复画面。Android 的输出尺寸由播放内核决定，可能只进行修复。'
      : '开启后先修复画面。输出宽高都超过片源的 1.2 倍时，播放器才会执行超分。';

  @override
  Widget build(BuildContext context) => RadioGroup<UpscaleMode>(
    groupValue: selected,
    onChanged: (mode) {
      if (mode != null) onChanged(mode);
    },
    child: Column(
      children: [
        for (final mode in UpscaleMode.values)
          RadioListTile<UpscaleMode>(
            contentPadding: padding,
            value: mode,
            title: Text(
              mode == UpscaleMode.off
                  ? mode.label
                  : '${mode.label} · CNN ${mode.model}',
            ),
            subtitle: Text(mode.description),
          ),
      ],
    ),
  );
}

Future<UpscaleMode?> chooseUpscale(
  BuildContext context,
  UpscaleMode initial, {
  required Size source,
  required ValueListenable<Rect?> output,
}) {
  String pixels(Size s) => '${s.width.toInt()}×${s.height.toInt()}';
  var selected = initial;
  return showDialog<UpscaleMode>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        title: const Text('Anime4K 超分辨率'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('仅本次播放生效，切集和换线时保留。'),
              if (!source.isEmpty)
                ValueListenableBuilder<Rect?>(
                  valueListenable: output,
                  builder: (context, rect, _) {
                    if (rect == null || rect.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        '片源 ${pixels(source)} · 当前输出 ${pixels(rect.size)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    );
                  },
                ),
              const SizedBox(height: 12),
              UpscaleChoices(selected, (mode) => update(() => selected = mode)),
              const SizedBox(height: 10),
              Text(
                UpscaleChoices.hint,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, selected),
            child: const Text('应用'),
          ),
        ],
      ),
    ),
  );
}

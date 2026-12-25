import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'theme.dart';

enum UpscaleGroup { general, anime }

enum UpscaleMode {
  off(
    '关闭',
    '',
    '保留播放器原始画面',
    group: null,
    minScale: 1.0,
    assetShaders: [],
    androidAssetShaders: [],
  ),
  cas(
    '清晰锐化',
    'AMD CAS',
    '超低负载对比度自适应锐化，几乎不占显卡，手机与核显首选',
    group: UpscaleGroup.general,
    minScale: 1.01,
    assetShaders: ['assets/shaders/CAS-scaled.glsl'],
    androidAssetShaders: ['assets/shaders/CAS.glsl'],
  ),
  fsr(
    '通用超分',
    'AMD FSR',
    '空间超分 + RCAS 锐化，影视与动漫通吃，流畅省电（仅桌面端）',
    group: UpscaleGroup.general,
    minScale: 1.01,
    assetShaders: ['assets/shaders/FSR.glsl'],
    androidAssetShaders: null,
  ),
  artCnn(
    '影视画质',
    'ArtCNN C4F16',
    '神经网络超分，真人影视肤质与细节自然不油画（需桌面 OpenGL 4.3+）',
    group: UpscaleGroup.general,
    minScale: 1.3,
    assetShaders: ['assets/shaders/ArtCNN_C4F16.glsl'],
    androidAssetShaders: null,
  ),
  artCnnHigh(
    '影视旗舰',
    'ArtCNN C4F32',
    '高精度神经网络超分，细节更扎实，建议桌面独立显卡使用',
    group: UpscaleGroup.general,
    minScale: 1.3,
    assetShaders: ['assets/shaders/ArtCNN_C4F32.glsl'],
    androidAssetShaders: null,
  ),
  light(
    '动漫轻量',
    'Anime4K S',
    '二次元线条修复增强 + 防高光溢出，优先流畅，手机可先试用',
    group: UpscaleGroup.anime,
    minScale: 1.2,
    assetShaders: [
      'assets/anime4k/Anime4K_Clamp_Highlights.glsl',
      'assets/anime4k/Anime4K_Restore_CNN_S.glsl',
      'assets/anime4k/Anime4K_Upscale_CNN_x2_S.glsl',
    ],
    androidAssetShaders: [
      'assets/anime4k/Anime4K_Clamp_Highlights.glsl',
      'assets/anime4k/Anime4K_Restore_CNN_S.glsl',
    ],
  ),
  balanced(
    '动漫均衡',
    'Anime4K M',
    '二次元线条修复增强 + 防高光溢出，兼顾细节与流畅度',
    group: UpscaleGroup.anime,
    minScale: 1.2,
    assetShaders: [
      'assets/anime4k/Anime4K_Clamp_Highlights.glsl',
      'assets/anime4k/Anime4K_Restore_CNN_M.glsl',
      'assets/anime4k/Anime4K_Upscale_CNN_x2_M.glsl',
    ],
    androidAssetShaders: [
      'assets/anime4k/Anime4K_Clamp_Highlights.glsl',
      'assets/anime4k/Anime4K_Restore_CNN_M.glsl',
    ],
  ),
  quality(
    '动漫高画质',
    'Anime4K VL',
    '二次元线条还原最强，显卡负载较高，可能增加功耗',
    group: UpscaleGroup.anime,
    minScale: 1.2,
    assetShaders: [
      'assets/anime4k/Anime4K_Clamp_Highlights.glsl',
      'assets/anime4k/Anime4K_Restore_CNN_VL.glsl',
      'assets/anime4k/Anime4K_Upscale_CNN_x2_VL.glsl',
    ],
    androidAssetShaders: [
      'assets/anime4k/Anime4K_Clamp_Highlights.glsl',
      'assets/anime4k/Anime4K_Restore_CNN_VL.glsl',
    ],
  );

  const UpscaleMode(
    this.label,
    this.model,
    this.description, {
    required this.group,
    required this.minScale,
    required this.assetShaders,
    required this.androidAssetShaders,
  });

  final String label, model, description;
  final UpscaleGroup? group;
  final double minScale;
  final List<String> assetShaders;
  final List<String>? androidAssetShaders;

  bool get supportedOnAndroid => androidAssetShaders != null;

  List<String> shadersFor({required bool android}) =>
      android ? (androidAssetShaders ?? const []) : assetShaders;

  String get displayTitle => model.isEmpty ? label : '$label · $model';

  List<String> get shaders => [
    for (final path in assetShaders) path.split('/').last,
  ];

  static UpscaleMode parse(Object? value) =>
      values.where((mode) => mode.name == value).firstOrNull ?? off;
}

class Anime4K {
  // Windows 的原生纹理默认为片源尺寸，单纯放大 Flutter 组件不会触发着色器超分。
  static Size? output(
    Size source,
    Size viewport, {
    UpscaleMode mode = UpscaleMode.balanced,
  }) {
    if (mode == UpscaleMode.off ||
        source.isEmpty ||
        viewport.isEmpty ||
        !source.isFinite ||
        !viewport.isFinite) {
      return null;
    }
    final scale = min(
      min(viewport.width / source.width, viewport.height / source.height),
      min(2.0, sqrt(3840 * 2160 / (source.width * source.height))),
    );
    if (scale <= mode.minScale) return null;
    return Size(
      (source.width * scale).roundToDouble(),
      (source.height * scale).roundToDouble(),
    );
  }

  static Future<List<String>> prepare(
    UpscaleMode mode,
    Directory directory, {
    bool? android,
  }) async {
    final useAndroid = android ?? Platform.isAndroid;
    final selected = mode.shadersFor(android: useAndroid);
    final paths = <String>[];
    for (final asset in selected) {
      final name = asset.split('/').last;
      final file = File.fromUri(directory.uri.resolve(name));
      final data = await rootBundle.load(asset);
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
    final effectiveMode = Platform.isAndroid && !mode.supportedOnAndroid
        ? UpscaleMode.cas
        : mode;
    final paths = effectiveMode == UpscaleMode.off
        ? <String>[]
        : await prepare(
            effectiveMode,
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
      ? '仅原生播放器生效。Android 端运行 1:1 锐化（AMD CAS）与 Anime4K 线条修复；FSR/ArtCNN 仅限桌面端。'
      : '仅原生播放器生效。输出画面大于片源时按需执行超分（影视推荐 AMD FSR / ArtCNN，动漫推荐 Anime4K）。';

  Widget _tile(UpscaleMode mode) {
    final disabled = Platform.isAndroid && !mode.supportedOnAndroid;
    return RadioListTile<UpscaleMode>(
      contentPadding: padding,
      value: mode,
      enabled: !disabled,
      title: Text(mode.displayTitle),
      subtitle: Text(
        disabled ? '${mode.description}（当前 Android 端暂不支持）' : mode.description,
      ),
    );
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: EdgeInsets.fromLTRB(
      padding.horizontal > 0 ? padding.horizontal / 2 : 4,
      10,
      padding.horizontal > 0 ? padding.horizontal / 2 : 4,
      2,
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: context.mint,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => RadioGroup<UpscaleMode>(
    groupValue: selected,
    onChanged: (mode) {
      if (mode != null) onChanged(mode);
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _tile(UpscaleMode.off),
        _heading(context, '影视与通用'),
        for (final mode in UpscaleMode.values.where(
          (m) => m.group == UpscaleGroup.general,
        ))
          _tile(mode),
        _heading(context, '动漫专用'),
        for (final mode in UpscaleMode.values.where(
          (m) => m.group == UpscaleGroup.anime,
        ))
          _tile(mode),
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
        title: const Text('超分辨率'),
        scrollable: true,
        content: SizedBox(
          width: 440,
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
              const SizedBox(height: 10),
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

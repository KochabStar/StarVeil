import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog.dart' show clock;
import 'player_gestures.dart';
import 'player_mpv.dart';

enum PlayerTool {
  rotate(LogicalKeyboardKey.keyR, 'R', '顺时针旋转 90°'),
  mirror(LogicalKeyboardKey.keyH, 'H', '水平镜像'),
  previousFrame(LogicalKeyboardKey.comma, ',', '上一帧'),
  nextFrame(LogicalKeyboardKey.period, '.', '下一帧'),
  markA(LogicalKeyboardKey.keyA, 'A', '设置 A 点'),
  markB(LogicalKeyboardKey.keyB, 'B', '设置 B 点'),
  clear(LogicalKeyboardKey.keyX, 'X', '清除 A-B 循环');

  const PlayerTool(this.key, this.shortcut, this.title);
  final LogicalKeyboardKey key;
  final String shortcut, title;

  String label(VideoView view, AbLoop loop) => switch (this) {
    rotate => '$title · 当前 ${view.turns * 90}°',
    mirror => '$title · ${view.mirrored ? '开' : '关'}',
    markA when loop.a != null => '$title · ${clock(loop.a!)}',
    markB when loop.b != null => '$title · ${clock(loop.b!)}',
    _ => title,
  };
}

List<PopupMenuEntry<PlayerTool>> playerTools(VideoView view, AbLoop loop) => [
  for (final tool in PlayerTool.values)
    PopupMenuItem(
      value: tool,
      enabled: tool != PlayerTool.clear || !loop.empty,
      child: Row(
        children: [
          Expanded(child: Text(tool.label(view, loop))),
          const SizedBox(width: 12),
          Text(tool.shortcut, style: const TextStyle(color: Colors.white60)),
        ],
      ),
    ),
];

class AbLoopTrack extends StatelessWidget {
  const AbLoopTrack({super.key, required this.loop, required this.total});
  final AbLoop loop;
  final Duration total;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 24).clamp(0.0, double.infinity);
        double x(Duration time) =>
            12 +
            width * (time.inMicroseconds / total.inMicroseconds).clamp(0, 1);
        Widget marker(Duration time, String label, Color color) => Positioned(
          left: x(time) - 7,
          top: label == 'A' ? -4 : 14,
          child: DecoratedBox(
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: SizedBox.square(
              dimension: 14,
              child: Center(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 10,
                    height: 1,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ),
        );
        return Stack(
          clipBehavior: Clip.none,
          children: [
            if (loop.active)
              Positioned(
                left: x(loop.a!),
                width: x(loop.b!) - x(loop.a!),
                top: 9,
                height: 6,
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xc0ffcb63), Color(0xc068ecff)],
                    ),
                  ),
                ),
              ),
            if (loop.a case final a?) marker(a, 'A', const Color(0xffffcb63)),
            if (loop.b case final b?) marker(b, 'B', const Color(0xff68ecff)),
          ],
        );
      },
    ),
  );
}

class PlayerPill extends StatelessWidget {
  const PlayerPill(
    this.text, {
    super.key,
    required this.background,
    required this.accent,
    this.onTap,
  });
  final String text;
  final Color background, accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: background,
    shape: StadiumBorder(
      side: BorderSide(color: accent.withValues(alpha: 0.45)),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: accent,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ),
  );
}

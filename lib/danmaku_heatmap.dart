import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'danmaku.dart';

List<double> computeDanmakuHeatmap(
  List<TimedComment> comments,
  Duration total, {
  int buckets = 60,
  int offset = 0,
}) {
  final length = total.inMilliseconds;
  if (comments.isEmpty || length <= 0 || buckets <= 0) return const [];
  final counts = List.filled(buckets, 0);
  for (final c in comments) {
    final ms = c.ms + offset;
    if (ms < 0 || ms > length) continue;
    counts[min(buckets - 1, ms * buckets ~/ length)]++;
  }
  // 边界补零，三点平均的公共系数在归一化时抵消。
  final smoothed = List.generate(
    buckets,
    (i) =>
        counts[i] +
        (i > 0 ? counts[i - 1] : 0) +
        (i + 1 < buckets ? counts[i + 1] : 0),
  );
  final peak = max(1, smoothed.reduce(max));
  return [for (final count in smoothed) count / peak];
}

class DanmakuHeatmap extends StatefulWidget {
  const DanmakuHeatmap({
    super.key,
    required this.comments,
    required this.total,
    required this.color,
    this.offset = 0,
  });
  final int offset;
  final List<TimedComment> comments;
  final Duration total;
  final Color color;

  @override
  State<DanmakuHeatmap> createState() => _DanmakuHeatmapState();
}

class _DanmakuHeatmapState extends State<DanmakuHeatmap> {
  List<double> _compute() => computeDanmakuHeatmap(
    widget.comments,
    widget.total,
    offset: widget.offset,
  );
  late List<double> values = _compute();

  @override
  void didUpdateWidget(DanmakuHeatmap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.comments != widget.comments ||
        oldWidget.total != widget.total ||
        oldWidget.offset != widget.offset) {
      values = _compute();
    }
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(painter: _Curve(values, widget.color)),
    ),
  );
}

class _Curve extends CustomPainter {
  _Curve(this.values, this.color);
  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty || size.isEmpty) return;
    final path = Path()..moveTo(0, size.height);
    for (var i = 0; i < values.length; i++) {
      path.lineTo(
        size.width * (i + .5) / values.length,
        size.height * (1 - values[i]),
      );
    }
    path.lineTo(size.width, size.height);
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: .22));
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..color = color.withValues(alpha: .7);
    canvas.drawPath(
      path,
      edge..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawPath(path, edge..maskFilter = null);
  }

  @override
  bool shouldRepaint(_Curve old) => old.values != values || old.color != color;
}

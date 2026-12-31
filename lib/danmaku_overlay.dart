import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'danmaku.dart';

class PositionedComment {
  const PositionedComment(this.comment, this.row, this.duration);
  final TimedComment comment;
  final int row, duration;
  double progress(int time) => (time - comment.ms) / duration;
}

/// 每条轨道在上一条弹幕离开后才重新使用。按媒体时间排布，拖动后能恢复同一画面。
class CommentSchedule {
  final List<PositionedComment> entries = [];
  static const maxLifetime = 14000;
  CommentSchedule(
    List<TimedComment> comments,
    int capacity,
    CommentStyle style,
  ) {
    if (capacity <= 0) return;
    final rows = max(1, (capacity * style.area.clamp(.25, 1)).floor());
    final free = List.filled(rows, 0);
    for (final c in style.filter(comments)) {
      if (free.where((v) => v > c.ms).length >= style.rows) continue;
      final i = c.mode == CommentMode.bottom
          ? free.lastIndexWhere((v) => v <= c.ms)
          : free.indexWhere((v) => v <= c.ms);
      if (i < 0) continue;
      final duration = c.mode == CommentMode.scroll
          ? (7000 / style.speed).round()
          : 4000;
      entries.add(PositionedComment(c, i, duration));
      free[i] = c.ms + duration;
    }
  }
  Iterable<PositionedComment> at(int time) sync* {
    int low = 0, high = entries.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (entries[mid].comment.ms < time - maxLifetime) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    for (int i = low; i < entries.length; i++) {
      final entry = entries[i];
      if (entry.comment.ms > time) break;
      if (time < entry.comment.ms + entry.duration) yield entry;
    }
  }
}

int commentCapacity(double height, CommentStyle style) {
  final reserved = style.protectSubtitle ? max(48.0, height * .16) : 0.0;
  return ((height - reserved - 12) / 30).floor().clamp(0, 48);
}

class DanmakuOverlayController {
  final _bounds = <TimedComment, Rect>{};

  TimedComment? hitTestComment(Offset point) {
    for (final entry in _bounds.entries) {
      if (entry.value.contains(point)) return entry.key;
    }
    return null;
  }
}

class DanmakuOverlay extends StatefulWidget {
  const DanmakuOverlay({
    super.key,
    required this.comments,
    required this.style,
    required this.time,
    required this.playing,
    required this.rate,
    this.controller,
  });
  final DanmakuOverlayController? controller;
  final List<TimedComment> comments;
  final CommentStyle style;
  final int time;
  final bool playing;
  final double rate;
  @override
  State<DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _DanmakuOverlayState extends State<DanmakuOverlay>
    with SingleTickerProviderStateMixin {
  late final ValueNotifier<int> frame = ValueNotifier(widget.time);
  late final Ticker ticker = createTicker((elapsed) {
    // 只补间相邻的播放进度事件，不让弹幕在缓冲期间持续前进。
    frame.value =
        widget.time +
        (min(400, elapsed.inMilliseconds - anchor) * widget.rate).round();
    last = elapsed.inMilliseconds;
  });
  int last = 0, anchor = 0, capacity = 0;
  CommentSchedule? schedule;
  // 每帧只移动已排版的文字（缓存布局宽度避免每帧重复 layout），离开画面的弹幕立即释放。
  final painters = <TimedComment, ({TextPainter painter, double maxWidth})>{};
  @override
  void initState() {
    super.initState();
    if (widget.playing) ticker.start();
  }

  @override
  void didUpdateWidget(DanmakuOverlay old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) old.controller?._bounds.clear();
    if (old.comments != widget.comments || old.style != widget.style) {
      schedule = null;
    }
    if (old.style.opacity != widget.style.opacity) {
      for (final entry in painters.values) {
        entry.painter.dispose();
      }
      painters.clear();
    }
    if (old.time != widget.time || old.playing != widget.playing) {
      frame.value = widget.time;
      anchor = last;
    }
    if (widget.playing != ticker.isActive) {
      anchor = last = 0;
      if (widget.playing) {
        ticker.start();
      } else {
        ticker.stop();
      }
    }
  }

  @override
  void dispose() {
    widget.controller?._bounds.clear();
    for (final entry in painters.values) {
      entry.painter.dispose();
    }
    ticker.dispose();
    frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: LayoutBuilder(
        builder: (_, box) {
          final rows = commentCapacity(box.maxHeight, widget.style);
          if (capacity != rows || schedule == null) {
            capacity = rows;
            schedule = CommentSchedule(widget.comments, rows, widget.style);
          }
          return CustomPaint(
            painter: _FramePainter(
              schedule!,
              frame,
              widget.style.opacity,
              painters,
              widget.controller,
            ),
          );
        },
      ),
    ),
  );
}

class _FramePainter extends CustomPainter {
  _FramePainter(
    this.schedule,
    this.frame,
    this.opacity,
    this.painters,
    this.controller,
  ) : super(repaint: frame);
  final DanmakuOverlayController? controller;
  final CommentSchedule schedule;
  final ValueNotifier<int> frame;
  final double opacity;
  final Map<TimedComment, ({TextPainter painter, double maxWidth})> painters;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    controller?._bounds.clear();
    final active = schedule.at(frame.value).toList();
    final activeSet = {for (final e in active) e.comment};
    painters.removeWhere((comment, cached) {
      if (activeSet.contains(comment)) return false;
      cached.painter.dispose();
      return true;
    });
    for (final entry in active) {
      final c = entry.comment;
      final scroll = c.mode == CommentMode.scroll;
      final desiredMaxWidth = scroll ? double.infinity : size.width;
      var cached = painters[c];
      if (cached == null) {
        final tp = TextPainter(
          text: TextSpan(
            text: c.text,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              height: 1.24,
              color: Color(0xff000000 | c.rgb).withValues(alpha: opacity),
              shadows: [
                Shadow(
                  color: Colors.black.withValues(alpha: opacity),
                  blurRadius: 3,
                  offset: const Offset(1, 1),
                ),
              ],
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: scroll ? null : '…',
        )..layout(maxWidth: desiredMaxWidth);
        cached = (painter: tp, maxWidth: desiredMaxWidth);
        painters[c] = cached;
      } else if (cached.maxWidth != desiredMaxWidth) {
        cached.painter.layout(maxWidth: desiredMaxWidth);
        cached = (painter: cached.painter, maxWidth: desiredMaxWidth);
        painters[c] = cached;
      }
      final painter = cached.painter;
      final x = scroll
          ? size.width -
                entry.progress(frame.value) * (size.width + painter.width)
          : (size.width - painter.width) / 2;
      final origin = Offset(x, 6.0 + entry.row * 30);
      painter.paint(canvas, origin);
      controller?._bounds[c] = (origin & painter.size).intersect(
        Offset.zero & size,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FramePainter old) =>
      old.controller != controller ||
      old.schedule != schedule ||
      old.opacity != opacity ||
      old.frame != frame;
}

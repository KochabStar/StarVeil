import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog.dart' show clock;
import 'player_gestures.dart';

class TransformedVideo extends StatelessWidget {
  const TransformedVideo({
    super.key,
    required this.view,
    required this.size,
    required this.child,
  });
  final VideoView view;
  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: Transform.translate(
      offset: view.boundedPan(size),
      child: Transform.scale(
        scaleX: view.mirrored ? -view.zoom : view.zoom,
        scaleY: view.zoom,
        child: RotatedBox(quarterTurns: view.turns, child: child),
      ),
    ),
  );
}

class PlayerGestureSurface extends StatefulWidget {
  const PlayerGestureSurface({
    super.key,
    required this.locked,
    required this.view,
    required this.size,
    required this.onView,
    required this.onTap,
    required this.onDoubleTap,
    required this.onHold,
    required this.onHoldMove,
    required this.onHoldEnd,
    required this.onSeekPreview,
    required this.onSeekEnd,
    required this.onBrightness,
    required this.onVolume,
    required this.child,
  });

  final bool locked;
  final VideoView view;
  final Size size;
  final ValueChanged<VideoView> onView;
  final VoidCallback onTap, onHold, onHoldEnd;
  final ValueChanged<TapZone> onDoubleTap;
  final ValueChanged<Offset> onHoldMove, onSeekPreview;
  final ValueChanged<bool> onSeekEnd;
  final ValueChanged<double> onBrightness, onVolume;
  final Widget child;

  @override
  State<PlayerGestureSurface> createState() => _PlayerGestureSurfaceState();
}

class _PlayerGestureSurfaceState extends State<PlayerGestureSurface> {
  final _pointers = <int, Offset>{};
  bool _multiple = false, _cancelled = false;
  Offset _origin = Offset.zero, _last = Offset.zero;
  SlideMode _mode = SlideMode.pending;
  VideoView _initialView = const VideoView();
  TapZone _zone = TapZone.playPause;

  // ScaleStart 已经过了手势识别阈值，保留落指位置以免丢失首段位移。
  void _down(PointerDownEvent event) {
    if (_pointers.isEmpty) {
      _multiple = false;
      _cancelled = false;
    } else {
      _multiple = true;
    }
    _pointers[event.pointer] = event.localPosition;
    _origin =
        _pointers.values.reduce((a, b) => a + b) / _pointers.length.toDouble();
  }

  void _start(ScaleStartDetails details) {
    _mode = SlideMode.pending;
    if (_pointers.isEmpty || details.pointerCount > 2) {
      _origin = details.localFocalPoint;
    }
    _last = _origin;
    _initialView = widget.view;
  }

  void _update(ScaleUpdateDetails details) {
    if (_cancelled || (_multiple && details.pointerCount < 2)) return;
    final current = details.localFocalPoint;
    final delta = current - _origin;
    if (_mode == SlideMode.pending || details.pointerCount >= 2) {
      _mode = slideMode(
        delta,
        pointers: details.pointerCount,
        left: _origin.dx < widget.size.width / 2,
      );
    }
    final dy = current.dy - _last.dy;
    switch (_mode) {
      case SlideMode.pending:
        return;
      case SlideMode.seek:
        widget.onSeekPreview(delta);
      case SlideMode.brightness:
        widget.onBrightness(-dy * 0.0045);
      case SlideMode.volume:
        widget.onVolume(-dy * 0.5);
      case SlideMode.transform:
        widget.onView(
          _initialView.pinch(widget.size, _origin, current, details.scale),
        );
    }
    _last = current;
  }

  void _end(ScaleEndDetails details) {
    // 增减手指也会结束一次缩放，此时不提交单指跳转。
    if (_mode == SlideMode.seek) {
      widget.onSeekEnd(!_multiple && !_cancelled && details.pointerCount == 0);
    }
    _mode = SlideMode.pending;
  }

  @override
  Widget build(BuildContext context) => widget.locked
      ? GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: widget.child,
        )
      : Listener(
          onPointerDown: _down,
          onPointerMove: (e) => _pointers[e.pointer] = e.localPosition,
          onPointerUp: (e) => _pointers.remove(e.pointer),
          onPointerCancel: (e) {
            _cancelled = true;
            _pointers.remove(e.pointer);
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onTap: widget.onTap,
            onDoubleTapDown: (d) =>
                _zone = tapZone(d.localPosition.dx, widget.size.width),
            onDoubleTap: () => widget.onDoubleTap(_zone),
            onLongPressStart: (_) => widget.onHold(),
            onLongPressMoveUpdate: (d) => widget.onHoldMove(d.offsetFromOrigin),
            onLongPressEnd: (_) => widget.onHoldEnd(),
            onLongPressCancel: widget.onHoldEnd,
            onScaleStart: _start,
            onScaleUpdate: _update,
            onScaleEnd: _end,
            child: widget.child,
          ),
        );
}

class PlayerHud extends StatelessWidget {
  const PlayerHud({
    super.key,
    required this.dragging,
    required this.dragOrigin,
    required this.dragCancelled,
    required this.total,
    required this.adjustHud,
    required this.buffering,
    required this.paused,
    required this.background,
    required this.accent,
  });

  final Duration? dragging, dragOrigin;
  final Duration total;
  final bool dragCancelled, buffering, paused;
  final Color background, accent;
  final ({IconData icon, String label, double value})? adjustHud;

  @override
  Widget build(BuildContext context) {
    if (dragging case final target?) {
      final time = dragOrigin == null
          ? '${clock(target)} / ${clock(total)}'
          : seekPreview(target, dragOrigin!);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: dragCancelled ? const Color(0xe68a2424) : background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: dragCancelled
                ? Colors.redAccent
                : accent.withValues(alpha: 0.35),
          ),
        ),
        child: Text(
          dragCancelled ? '$time\n松手取消跳转' : time,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 20,
            color: Colors.white,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      );
    }
    if (adjustHud != null) {
      return Container(
        width: 180,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: accent.withValues(alpha: 0.35)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(adjustHud!.icon, color: accent, size: 20),
                const SizedBox(width: 8),
                Text(
                  adjustHud!.label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: adjustHud!.value,
                minHeight: 4,
                backgroundColor: Colors.white24,
                valueColor: AlwaysStoppedAnimation(accent),
              ),
            ),
          ],
        ),
      );
    }
    if (buffering) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: accent.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2.2, color: accent),
            ),
            const SizedBox(width: 10),
            const Text(
              '缓冲中…',
              style: TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }
    if (paused) {
      return Container(
        width: 64,
        height: 64,
        decoration: const BoxDecoration(
          color: Colors.black45,
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.play_arrow_rounded,
          size: 42,
          color: Colors.white,
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

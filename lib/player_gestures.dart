import 'dart:async';
import 'dart:ui';

import 'catalog.dart' show clock;

const longPressRates = [1.5, 2.0, 2.5, 3.0];
const _verticalThreshold = 64.0;

enum DoubleTapMode { playPauseAndSeek, fullscreen }

enum TapZone { rewind, playPause, forward }

enum SlideMode { pending, seek, brightness, volume, transform }

double initialBoostRate(double current, double configured) =>
    current >= configured ? longPressRates.last : configured;

double slideBoostRate(double start, double dx) {
  final steps = (dx / 48).truncate();
  final index = longPressRates.indexOf(start) + steps;
  return longPressRates[index.clamp(0, longPressRates.length - 1)];
}

bool locksBoost(double dy) => dy > _verticalThreshold;
bool cancelsSeek(double dy) => dy < -_verticalThreshold;

/// 按键松开前只允许触发一次长按，失焦后的重复事件不能重新启动计时。
class RightArrowHold {
  RightArrowHold(this.onHold);
  final void Function() onHold;
  Timer? _timer;

  void down() {
    _timer ??= Timer(const Duration(milliseconds: 260), onHold);
  }

  void repeat() {
    if (_timer?.isActive != true) return;
    _timer!.cancel();
    onHold();
  }

  bool up() {
    final short = _timer?.isActive == true;
    cancel();
    return short;
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}

TapZone tapZone(double x, double width) {
  if (x < width / 3) return TapZone.rewind;
  if (x >= width * 2 / 3) return TapZone.forward;
  return TapZone.playPause;
}

class SeekBurst {
  Duration? _last;
  int _seconds = 0;

  int add(int delta, Duration now) {
    final last = _last;
    if (last == null ||
        now - last > const Duration(seconds: 1) ||
        delta.sign != _seconds.sign) {
      _seconds = 0;
    }
    _last = now;
    return _seconds += delta;
  }
}

String seekPreview(Duration target, Duration start) {
  final delta = target - start;
  return '${clock(target)} (${delta.isNegative ? '-' : '+'}${clock(delta.abs())})';
}

SlideMode slideMode(Offset delta, {required int pointers, required bool left}) {
  if (pointers >= 2) return SlideMode.transform;
  if (delta.distance < 6) return SlideMode.pending;
  if (delta.dx.abs() >= delta.dy.abs()) return SlideMode.seek;
  return left ? SlideMode.brightness : SlideMode.volume;
}

class VideoView {
  const VideoView({
    this.zoom = 1,
    this.pan = Offset.zero,
    this.turns = 0,
    this.mirrored = false,
  });
  final double zoom;
  final Offset pan;
  final int turns;
  final bool mirrored;

  bool get changed => zoom != 1 || pan.distance > 1 || turns != 0 || mirrored;

  VideoView rotate() => VideoView(
    zoom: zoom,
    pan: pan,
    turns: (turns + 1) % 4,
    mirrored: mirrored,
  );
  VideoView mirror() =>
      VideoView(zoom: zoom, pan: pan, turns: turns, mirrored: !mirrored);

  // 保证画面中心始终留在视口内，窗口缩放时也重新约束。
  Offset boundedPan(Size size) => _bound(pan, size);

  static Offset _bound(Offset offset, Size size) => Offset(
    offset.dx.clamp(-size.width * 0.45, size.width * 0.45),
    offset.dy.clamp(-size.height * 0.45, size.height * 0.45),
  );

  VideoView pinch(Size size, Offset start, Offset current, double scale) {
    final next = (zoom * scale).clamp(0.5, 3.0);
    final anchor = start - size.center(Offset.zero) - boundedPan(size);
    final offset = current - size.center(Offset.zero) - anchor * (next / zoom);
    return VideoView(
      zoom: next,
      pan: _bound(offset, size),
      turns: turns,
      mirrored: mirrored,
    );
  }
}

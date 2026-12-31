import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'player_system.dart';

/// 只在全屏控制栏可见时挂载，局部刷新不会重建视频或手势层。
class PlayerStatusBar extends StatefulWidget {
  const PlayerStatusBar({super.key, required this.system, this.readSpeed});

  final PlayerSystem system;
  final Future<String?> Function()? readSpeed;

  @override
  State<PlayerStatusBar> createState() => _PlayerStatusBarState();
}

class _PlayerStatusBarState extends State<PlayerStatusBar> {
  late final Timer _timer;
  BatteryStatus _battery = noBattery;
  String _speed = '0 KB/s';
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    _updateBattery();
    _updateSpeed();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (timer.tick % 30 == 0) _updateBattery();
      _updateSpeed();
      setState(() {});
    });
  }

  Future<void> _updateBattery() async {
    final battery = await widget.system.getBatteryStatus();
    if (mounted && battery != _battery) setState(() => _battery = battery);
  }

  Future<void> _updateSpeed() async {
    final read = widget.readSpeed;
    if (read == null || _reading) return;
    _reading = true;
    try {
      final speed = formatCacheSpeed(num.tryParse(await read() ?? '') ?? 0);
      if (mounted && speed != _speed) setState(() => _speed = speed);
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    String digits(int n) => n.toString().padLeft(2, '0');
    return Align(
      alignment: Alignment.centerRight,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: DefaultTextStyle(
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.readSpeed != null) ...[
                Text(_speed),
                const SizedBox(width: 12),
              ],
              if (_battery.hasBattery) ...[
                Icon(
                  _battery.charging
                      ? Icons.battery_charging_full_rounded
                      : _battery.level <= 15
                      ? Icons.battery_alert_rounded
                      : Icons.battery_std_rounded,
                  size: 16,
                  color: Colors.white,
                ),
                Text('${_battery.level}%'),
                const SizedBox(width: 12),
              ],
              Text('${digits(now.hour)}:${digits(now.minute)}'),
            ],
          ),
        ),
      ),
    );
  }
}

class OrientationButton extends StatelessWidget {
  const OrientationButton({
    super.key,
    required this.mode,
    required this.onSelected,
  });
  final OrientationMode mode;
  final ValueChanged<OrientationMode> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<OrientationMode>(
    tooltip: '屏幕方向',
    initialValue: mode,
    icon: Icon(switch (mode) {
      OrientationMode.landscape => Icons.screen_lock_landscape_rounded,
      OrientationMode.portrait => Icons.screen_lock_portrait_rounded,
      _ => Icons.screen_rotation_rounded,
    }, color: Colors.white),
    onSelected: onSelected,
    itemBuilder: (_) => const [
      PopupMenuItem(value: OrientationMode.auto, child: Text('跟随视频方向')),
      PopupMenuItem(value: OrientationMode.landscape, child: Text('锁定横屏')),
      PopupMenuItem(value: OrientationMode.portrait, child: Text('锁定竖屏')),
      PopupMenuItem(value: OrientationMode.system, child: Text('跟随系统')),
    ],
  );
}

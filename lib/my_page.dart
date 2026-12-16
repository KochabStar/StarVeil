import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'library.dart';
import 'settings.dart';
import 'theme.dart';

class MyPage extends StatelessWidget {
  const MyPage(
    this.lib, {
    super.key,
    required this.open,
    required this.history,
    required this.downloads,
  });
  final Library lib;
  final ValueChanged<SettingsSection> open;
  final VoidCallback history, downloads;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final inset = box.maxWidth < 600 ? 16.0 : 32.0;
      final available = box.maxWidth - 2 * inset;
      final large = MediaQuery.textScalerOf(context).scale(16) > 24;
      final wide = available >= 840 && !large;
      final colors = context.palette;
      final works = lib.history.values.map((w) => w.line.work).toSet();
      final stats = _Stats(
        works.length,
        lib.history.length,
        wide: wide,
        hasLocal: lib.history.values.any((w) => w.line.local),
      );
      final tools = _Pair(
        stack: available < 280 || large,
        left: _Tool(
          Icons.history_rounded,
          '历史记录',
          lib.history.isEmpty ? '暂无观看记录' : '查看观看记录',
          history,
          background: colors.secondaryContainer,
          foreground: colors.onSecondaryContainer,
          compact: !wide,
        ),
        right: ListenableBuilder(
          listenable: lib.downloads,
          builder: (context, _) {
            final count = lib.downloads.tasks.length;
            return _Tool(
              Icons.download_rounded,
              '离线下载',
              count == 0 ? '管理离线内容' : '$count 集下载任务',
              downloads,
              background: colors.tertiaryContainer,
              foreground: colors.onTertiaryContainer,
              compact: !wide,
            );
          },
        ),
      );
      final sync = lib.account == null
          ? '跨设备同步数据'
          : '@${lib.account!.username}';
      return SingleChildScrollView(
        key: const PageStorageKey('profile'),
        padding: EdgeInsets.fromLTRB(inset, 12, inset, 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (wide) ...[
                  _Pair(
                    gap: 20,
                    left: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '个人中心',
                            style: Theme.of(context).textTheme.displaySmall
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                        _Badge(
                          Icons.sentiment_satisfied_alt_rounded,
                          colors.tertiaryContainer,
                          colors.onTertiaryContainer,
                          64,
                        ),
                      ],
                    ),
                    right: stats,
                  ),
                  const SizedBox(height: 28),
                  _Pair(left: rules(context), right: tools),
                  const SizedBox(height: 12),
                  _Pair(
                    left: preferences(context),
                    right: _Pair(
                      left: _Tool(
                        Icons.cloud_sync_rounded,
                        '同步备份',
                        sync,
                        () => open(SettingsSection.sync),
                      ),
                      right: _Tool(
                        Icons.cleaning_services_rounded,
                        '存储管理',
                        '图片缓存与离线内容',
                        () => open(SettingsSection.storage),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Center(
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.surfaceContainerLow,
                        foregroundColor: colors.onSurfaceVariant,
                      ),
                      onPressed: () => open(SettingsSection.about),
                      icon: const Icon(Icons.info_outline_rounded, size: 20),
                      label: const Text('关于 StarVeil'),
                    ),
                  ),
                ] else ...[
                  stats,
                  const SizedBox(height: 12),
                  tools,
                  section(context, '内容与偏好', [
                    SettingsSection.sources,
                    SettingsSection.display,
                    SettingsSection.player,
                    SettingsSection.comments,
                  ]),
                  section(context, '数据与应用', [
                    SettingsSection.sync,
                    SettingsSection.storage,
                    SettingsSection.about,
                  ]),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget section(
    BuildContext context,
    String title,
    List<SettingsSection> entries,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 8),
        child: Text(
          title,
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(color: context.mint),
        ),
      ),
      Material(
        color: context.panel,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(22),
        child: Column(
          children: [
            for (final item in entries)
              ListTile(
                leading: Icon(item.icon),
                trailing: const Icon(Icons.chevron_right_rounded),
                title: Text(switch (item) {
                  SettingsSection.about => '关于 StarVeil',
                  SettingsSection.sync => '同步备份',
                  SettingsSection.sources => '规则设置',
                  _ => item.label,
                }),
                onTap: () => open(item),
              ),
          ],
        ),
      ),
    ],
  );

  Widget rules(BuildContext context) {
    final colors = context.palette;
    return Material(
      color: colors.primary,
      clipBehavior: Clip.antiAlias,
      borderRadius: const BorderRadius.all(Radius.circular(28))
          .copyWith(topRight: const Radius.circular(64)),
      child: InkWell(
        onTap: () => open(SettingsSection.sources),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '规则设置',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            color: colors.onPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text('管理番剧来源', style: TextStyle(color: colors.onPrimary)),
                    const SizedBox(height: 20),
                    DecoratedBox(
                      decoration: ShapeDecoration(
                        color: colors.onPrimary,
                        shape: const StadiumBorder(),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          color: colors.primary,
                          size: 20,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _Badge(
                Icons.extension_rounded,
                colors.primaryContainer,
                colors.onPrimaryContainer,
                80,
                clover: true,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget preferences(BuildContext context) {
    final colors = context.palette;
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(28),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '偏好设置',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            Row(
              spacing: 4,
              children: [
                for (final (item, title, icon) in [
                  (SettingsSection.display, '外观', Icons.palette_rounded),
                  (SettingsSection.player, '播放', Icons.play_circle_rounded),
                  (SettingsSection.comments, '弹幕', Icons.subtitles_rounded),
                ])
                  Expanded(
                    child: Material(
                      color: colors.secondaryContainer,
                      clipBehavior: Clip.antiAlias,
                      borderRadius: BorderRadius.horizontal(
                        left: Radius.circular(
                          item == SettingsSection.display ? 24 : 8,
                        ),
                        right: Radius.circular(
                          item == SettingsSection.comments ? 24 : 8,
                        ),
                      ),
                      child: InkWell(
                        onTap: () => open(item),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          child: Column(
                            children: [
                              Icon(
                                icon,
                                size: 28,
                                color: colors.onSecondaryContainer,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                title,
                                style: TextStyle(
                                  color: colors.onSecondaryContainer,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats(
    this.works,
    this.items, {
    required this.wide,
    required this.hasLocal,
  });
  final int works, items;
  final bool wide, hasLocal;

  @override
  Widget build(BuildContext context) {
    final colors = context.palette;
    final text = Theme.of(context).textTheme;
    Widget stat(int number, String label) => Expanded(
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '$number',
              style: text.displaySmall?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            style: text.labelMedium?.copyWith(color: context.muted),
          ),
        ],
      ),
    );
    return Material(
      color: wide ? colors.surfaceContainerHigh : colors.secondaryContainer,
      borderRadius: BorderRadius.circular(wide ? 48 : 28),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (wide)
              Text(
                '观看统计',
                style: text.labelMedium?.copyWith(color: context.muted),
              )
            else
              Row(
                children: [
                  _Badge(
                    Icons.sentiment_satisfied_alt_rounded,
                    colors.primary,
                    colors.onPrimary,
                    32,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '观看足迹',
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                stat(works, hasLocal ? '看过作品' : '看过番剧'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    color: context.mint,
                    size: 20,
                  ),
                ),
                stat(items, '观看集数'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool(
    this.icon,
    this.title,
    this.caption,
    this.onTap, {
    this.background,
    this.foreground,
    this.compact = false,
  });
  final IconData icon;
  final String title, caption;
  final VoidCallback onTap;
  final Color? background, foreground;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = foreground ?? context.palette.onSurface;
    return Material(
      color: background ?? context.panel,
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.all(compact ? 16 : 20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(icon, color: color, size: compact ? 24 : 30),
                  Icon(Icons.arrow_forward_rounded, color: color, size: 20),
                ],
              ),
              SizedBox(height: compact ? 12 : 26),
              Text(
                title,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: color, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                caption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pair extends StatelessWidget {
  const _Pair({
    required this.left,
    required this.right,
    this.stack = false,
    this.gap = 12,
  });
  final Widget left, right;
  final bool stack;
  final double gap;
  @override
  Widget build(BuildContext context) => stack
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: gap,
          children: [left, right],
        )
      : IntrinsicHeight(
          child: Row(
            spacing: gap,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: left),
              Expanded(child: right),
            ],
          ),
        );
}

class _Badge extends StatelessWidget {
  const _Badge(
    this.icon,
    this.fill,
    this.ink,
    this.size, {
    this.clover = false,
  });
  final IconData icon;
  final Color fill, ink;
  final double size;
  final bool clover;
  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _Petals(fill, clover),
    child: SizedBox.square(
      dimension: size,
      child: Icon(icon, size: size * .44, color: ink),
    ),
  );
}

class _Petals extends CustomPainter {
  const _Petals(this.color, this.clover);
  final Color color;
  final bool clover;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final path = Path();
    if (clover) {
      for (var i = 0; i < 4; i++) {
        final offset = Offset.fromDirection(
          math.pi * (.25 + i * .5),
          size.width * .255,
        );
        path.addOval(
          Rect.fromCircle(center: center + offset, radius: size.width * .29),
        );
      }
      canvas.drawPath(path, Paint()..color = color);
      return;
    }
    for (var i = 0; i < 128; i++) {
      final angle = i * math.pi / 64;
      final radius = size.width * (.46 + .035 * math.cos(8 * angle));
      final point = center + Offset.fromDirection(angle, radius);
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    canvas.drawPath(path..close(), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Petals old) => color != old.color || clover != old.clover;
}

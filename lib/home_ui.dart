import 'dart:math' show max;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'bangumi.dart';
import 'catalog.dart';
import 'discovery.dart';
import 'library.dart';
import 'placeholder_card.dart';
import 'posters.dart';
import 'theme.dart';

class HomeDiscoveryStrip extends StatelessWidget {
  const HomeDiscoveryStrip({super.key, required this.onOpen});

  final ValueChanged<BrowseTab> onOpen;

  @override
  Widget build(BuildContext context) {
    final items = const [
      (BrowseTab.calendar, '新番时间表', '今日与每周放送', Icons.calendar_today_rounded),
      (
        BrowseTab.ranking,
        '动画排行榜',
        'Bangumi 热门榜单',
        Icons.local_fire_department_rounded,
      ),
      (BrowseTab.search, 'Bangumi 搜番', '按片名查找资料', Icons.travel_explore_rounded),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 620;
        if (wide) {
          return Row(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(
                  child: _DiscoveryTile(
                    title: items[i].$2,
                    subtitle: items[i].$3,
                    icon: items[i].$4,
                    onTap: () => onOpen(items[i].$1),
                  ),
                ),
              ],
            ],
          );
        }
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in items)
              Material(
                color: context.palette.surfaceContainerLow,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onOpen(item.$1),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(item.$4, size: 17, color: context.mint),
                        const SizedBox(width: 7),
                        Text(
                          item.$2,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DiscoveryTile extends StatefulWidget {
  const _DiscoveryTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_DiscoveryTile> createState() => _DiscoveryTileState();
}

class _DiscoveryTileState extends State<_DiscoveryTile> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    final borderColor = hovered
        ? context.mint.withValues(alpha: .55)
        : context.palette.outlineVariant.withValues(alpha: .35);
    return MouseRegion(
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          color: hovered
              ? context.palette.surfaceContainer
              : context.palette.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: borderColor),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: context.palette.primaryContainer.withValues(
                        alpha: .65,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(widget.icon, size: 17, color: context.mint),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          widget.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: context.muted),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 17,
                    color: context.muted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HomeHeroCard extends StatelessWidget {
  const HomeHeroCard({
    super.key,
    required this.resume,
    required this.hasSources,
    required this.onResume,
    required this.onDetails,
    required this.onOpenFile,
    required this.onSecondaryEmpty,
  });

  final Watch? resume;
  final bool hasSources;
  final VoidCallback onResume;
  final VoidCallback onDetails;
  final VoidCallback onOpenFile;
  final VoidCallback onSecondaryEmpty;

  String _remaining(Watch w) {
    final left = w.duration - w.position;
    if (left <= Duration.zero) return '';
    final minutes = left.inMinutes;
    if (minutes <= 0) return '剩余不足 1 分钟';
    return '剩余 $minutes 分钟';
  }

  @override
  Widget build(BuildContext context) {
    final w = resume;
    final subject = w == null ? null : Subject.parse(w.line.data['subject']);
    final seed = subject?.id ?? w?.line.title.hashCode ?? 1;
    final cover = subject?.cover ?? '';
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint = dark ? const Color(0xff152218) : const Color(0xffe9f3e5);
    final progress = w == null
        ? 0.0
        : (w.position.inMilliseconds / max(1, w.duration.inMilliseconds)).clamp(
            0.0,
            1.0,
          );
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < 540;
          return Stack(
            children: [
              Positioned.fill(
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                  child: Transform.scale(
                    scale: 1.15,
                    child: PosterPlaceholder(
                      variant: seed,
                      portrait: false,
                      title: w?.line.title ?? '',
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: compact
                          ? Alignment.bottomCenter
                          : Alignment.centerLeft,
                      end: compact
                          ? Alignment.topCenter
                          : Alignment.centerRight,
                      colors: [
                        tint.withValues(alpha: dark ? .92 : .94),
                        tint.withValues(alpha: dark ? .76 : .80),
                        tint.withValues(alpha: dark ? .45 : .42),
                      ],
                      stops: const [0, .58, 1],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(compact ? 16 : 20),
                child: w != null
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: compact ? 74 : 96,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x40000000),
                                    blurRadius: 14,
                                    offset: Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Poster(
                                seed,
                                cover: cover,
                                title: w.line.title,
                              ),
                            ),
                          ),
                          SizedBox(width: compact ? 14 : 22),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: context.palette.primaryContainer
                                        .withValues(alpha: .85),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    w.line.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color:
                                          context.palette.onPrimaryContainer,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  w.line.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: compact ? 19 : 23,
                                    fontWeight: FontWeight.bold,
                                    height: 1.25,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 2,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      '${clock(w.position)} / ${clock(w.duration)}',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: context.muted,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    if (_remaining(w).isNotEmpty)
                                      Text(
                                        _remaining(w),
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: context.mint,
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: LinearProgressIndicator(
                                    value: progress,
                                    minHeight: 5,
                                    backgroundColor: context.palette.onSurface
                                        .withValues(alpha: .14),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: [
                                    FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        shape: const StadiumBorder(),
                                        minimumSize: const Size(0, 42),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 18,
                                        ),
                                      ),
                                      onPressed: onResume,
                                      icon: const Icon(
                                        Icons.play_arrow_rounded,
                                      ),
                                      label: const Text('继续观看'),
                                    ),
                                    OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                        shape: const StadiumBorder(),
                                        minimumSize: const Size(0, 42),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                        ),
                                      ),
                                      onPressed: onDetails,
                                      child: const Text('查看详情'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: context.palette.primaryContainer
                                  .withValues(alpha: .75),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '本地与自定义来源 · 无需账号',
                              style: TextStyle(
                                color: context.palette.onPrimaryContainer,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '从一个视频开始',
                            style: TextStyle(
                              fontSize: compact ? 22 : 26,
                              fontWeight: FontWeight.bold,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '打开本地视频，或从时间表与排行榜挑选想看的番剧。',
                            style: TextStyle(
                              color: context.muted,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  shape: const StadiumBorder(),
                                  minimumSize: const Size(0, 44),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                  ),
                                ),
                                onPressed: onOpenFile,
                                icon: const Icon(Icons.folder_open_rounded),
                                label: const Text('打开文件'),
                              ),
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  shape: const StadiumBorder(),
                                  minimumSize: const Size(0, 44),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                ),
                                onPressed: onSecondaryEmpty,
                                child: Text(hasSources ? '搜索作品' : '添加来源'),
                              ),
                            ],
                          ),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(
    this.title, {
    super.key,
    this.count,
    this.trailing,
  });

  final String title;
  final int? count;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 12),
    child: SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (count != null && count! > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: context.palette.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: context.muted,
                    ),
                  ),
                ),
              ],
            ],
          ),
          ?trailing,
        ],
      ),
    ),
  );
}

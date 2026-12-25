import 'dart:math' show max;

import 'package:material_ui/material_ui.dart';

import 'bangumi.dart';
import 'catalog.dart';
import 'library.dart';
import 'posters.dart';
import 'theme.dart';

enum ShelfTab { favorites, follows, history }

class ShelfHeaderBar extends StatelessWidget {
  const ShelfHeaderBar({
    super.key,
    required this.tab,
    required this.onSelect,
    required this.onLocalVideos,
    this.favoriteCount = 0,
    this.followCount = 0,
    this.historyCount = 0,
    this.localVideoCount = 0,
    this.showDownloads = false,
    this.downloadCount = 0,
    this.onDownloads,
  });

  final ShelfTab tab;
  final ValueChanged<ShelfTab> onSelect;
  final VoidCallback onLocalVideos;
  final int favoriteCount;
  final int followCount;
  final int historyCount;
  final int localVideoCount;
  final bool showDownloads;
  final int downloadCount;
  final VoidCallback? onDownloads;

  @override
  Widget build(BuildContext context) {
    final colors = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hasStats = favoriteCount + followCount + historyCount > 0;
    final summary = hasStats
        ? '收藏 $favoriteCount · 追更 $followCount · 历史 $historyCount'
        : '整理你的收藏、追更提醒与观看记录';

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(18, 16, 16, 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  colors.primaryContainer.withValues(alpha: dark ? .30 : .42),
                  colors.surfaceContainerLow,
                ],
              ),
              border: Border.all(
                color: colors.outlineVariant.withValues(alpha: .28),
              ),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 14,
              runSpacing: 12,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer.withValues(alpha: .88),
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Icon(
                        Icons.video_library_rounded,
                        size: 22,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            '个人片库',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            summary,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: context.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _ShelfToolTile(
                      icon: Icons.folder_open_rounded,
                      label: '本地视频',
                      count: localVideoCount,
                      background: colors.secondaryContainer.withValues(
                        alpha: dark ? .75 : .85,
                      ),
                      foreground: colors.onSecondaryContainer,
                      onTap: onLocalVideos,
                    ),
                    if (showDownloads && onDownloads != null)
                      _ShelfToolTile(
                        icon: Icons.download_done_rounded,
                        label: '离线下载',
                        count: downloadCount,
                        background: colors.tertiaryContainer.withValues(
                          alpha: dark ? .75 : .85,
                        ),
                        foreground: colors.onTertiaryContainer,
                        onTap: onDownloads!,
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: colors.outlineVariant.withValues(alpha: .24),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (value, icon, label, count) in [
                    (
                      ShelfTab.favorites,
                      Icons.bookmark_rounded,
                      '收藏',
                      favoriteCount,
                    ),
                    (
                      ShelfTab.follows,
                      Icons.notifications_active_rounded,
                      '追更',
                      followCount,
                    ),
                    (
                      ShelfTab.history,
                      Icons.history_rounded,
                      '历史',
                      historyCount,
                    ),
                  ])
                    _ShelfTabPill(
                      icon: icon,
                      label: label,
                      count: count,
                      selected: tab == value,
                      onTap: () => onSelect(value),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShelfTabPill extends StatelessWidget {
  const _ShelfTabPill({
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.palette;
    final ink = selected ? colors.onPrimary : context.muted;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: selected ? colors.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: ink),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? colors.onPrimary.withValues(alpha: .2)
                          : colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShelfToolTile extends StatefulWidget {
  const _ShelfToolTile({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
    this.count = 0,
  });

  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;
  final int count;
  final VoidCallback onTap;

  @override
  State<_ShelfToolTile> createState() => _ShelfToolTileState();
}

class _ShelfToolTileState extends State<_ShelfToolTile> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: AnimatedScale(
        scale: hovered ? 1.02 : 1.0,
        duration: const Duration(milliseconds: 140),
        child: Material(
          color: widget.background,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(widget.icon, size: 17, color: widget.foreground),
                  const SizedBox(width: 7),
                  Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: widget.foreground,
                    ),
                  ),
                  if (widget.count > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: widget.foreground.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${widget.count}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: widget.foreground,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ShelfFavoritesControls extends StatelessWidget {
  const ShelfFavoritesControls({
    super.key,
    required this.totalCount,
    required this.counts,
    required this.statusFilter,
    required this.sort,
    required this.onStatus,
    required this.onSort,
  });

  final int totalCount;
  final Map<WatchStatus, int> counts;
  final WatchStatus? statusFilter;
  final String sort;
  final ValueChanged<WatchStatus?> onStatus;
  final ValueChanged<String> onSort;

  @override
  Widget build(BuildContext context) {
    final colors = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _FilterPill(
                  label: '全部 ($totalCount)',
                  selected: statusFilter == null,
                  onTap: () => onStatus(null),
                ),
                for (final s in WatchStatus.values)
                  _FilterPill(
                    label: counts[s]! > 0
                        ? '${s.label} (${counts[s]})'
                        : s.label,
                    selected: statusFilter == s,
                    onTap: () => onStatus(s),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: colors.outlineVariant.withValues(alpha: .24),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 7, right: 4),
                  child: Icon(
                    Icons.sort_rounded,
                    size: 15,
                    color: context.muted,
                  ),
                ),
                for (final (value, label) in const [
                  ('default', '默认'),
                  ('score', '评分'),
                  ('title', '片名'),
                ])
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    decoration: BoxDecoration(
                      color: sort == value
                          ? colors.secondaryContainer
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () => onSort(value),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          child: Text(
                            label,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: sort == value
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: sort == value
                                  ? colors.onSecondaryContainer
                                  : context.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.palette;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          color: selected
              ? colors.primaryContainer
              : colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? colors.primary.withValues(alpha: .35)
                : colors.outlineVariant.withValues(alpha: .25),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? colors.onPrimaryContainer : context.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ShelfHistorySearchBar extends StatelessWidget {
  const ShelfHistorySearchBar({
    super.key,
    required this.controller,
    required this.hasQuery,
    required this.hasHistory,
    required this.onChanged,
    required this.onClearQuery,
    required this.onClearAll,
  });

  final TextEditingController controller;
  final bool hasQuery;
  final bool hasHistory;
  final ValueChanged<String> onChanged;
  final VoidCallback onClearQuery;
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    final colors = context.palette;
    return Row(
      children: [
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: colors.outlineVariant.withValues(alpha: .3),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 19, color: context.muted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      onChanged: onChanged,
                      style: const TextStyle(fontSize: 14),
                      decoration: InputDecoration(
                        hintText: '搜索本机片名或集号',
                        hintStyle: TextStyle(color: context.muted, fontSize: 14),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  if (hasQuery)
                    IconButton(
                      tooltip: '清除搜索',
                      visualDensity: VisualDensity.compact,
                      onPressed: onClearQuery,
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: context.muted,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (hasHistory) ...[
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              minimumSize: const Size(0, 42),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            onPressed: onClearAll,
            icon: const Icon(Icons.delete_sweep_outlined, size: 18),
            label: const Text('清空'),
          ),
        ],
      ],
    );
  }
}

class ShelfHistoryCard extends StatefulWidget {
  const ShelfHistoryCard({
    super.key,
    required this.watch,
    required this.onResume,
    required this.onDetails,
    required this.onRemove,
    this.subject,
  });

  final Watch watch;
  final Subject? subject;
  final VoidCallback onResume;
  final VoidCallback onDetails;
  final VoidCallback onRemove;

  @override
  State<ShelfHistoryCard> createState() => _ShelfHistoryCardState();
}

class _ShelfHistoryCardState extends State<ShelfHistoryCard> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.palette;
    final watch = widget.watch;
    final line = watch.line;
    final seed = widget.subject?.id ?? line.title.hashCode;
    final cover = widget.subject?.cover ?? '';
    final ratio = watch.duration <= Duration.zero
        ? (watch.done ? 1.0 : 0.0)
        : (watch.position.inMilliseconds / max(1, watch.duration.inMilliseconds))
              .clamp(0.0, 1.0);
    final progressText = watch.done
        ? '已看完'
        : watch.duration > Duration.zero
        ? '${clock(watch.position)} / ${clock(watch.duration)}'
        : clock(watch.position);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: MouseRegion(
        onEnter: (_) => setState(() => hovered = true),
        onExit: (_) => setState(() => hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            color: hovered
                ? colors.surfaceContainer
                : colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: hovered
                  ? colors.primary.withValues(alpha: .42)
                  : colors.outlineVariant.withValues(alpha: .22),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onResume,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    SizedBox(
                      width: 56,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x28000000),
                                  blurRadius: 8,
                                  offset: Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Poster(
                              seed,
                              cover: cover,
                              title: line.title,
                            ),
                          ),
                          AnimatedOpacity(
                            opacity: hovered ? 1 : 0,
                            duration: const Duration(milliseconds: 150),
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: colors.primary.withValues(alpha: .9),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                                color: colors.onPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            line.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.primaryContainer.withValues(
                                    alpha: .78,
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  line.label,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: colors.onPrimaryContainer,
                                  ),
                                ),
                              ),
                              Text(
                                progressText,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: watch.done
                                      ? context.mint
                                      : context.muted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              Text(
                                '· ${line.local ? '本地文件' : line.sourceName}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: context.muted,
                                ),
                              ),
                            ],
                          ),
                          if (ratio > 0) ...[
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: ratio,
                                minHeight: 4,
                                backgroundColor: colors.onSurface.withValues(
                                  alpha: .1,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: '作品详情',
                      onPressed: widget.onDetails,
                      icon: Icon(
                        Icons.info_outline_rounded,
                        size: 19,
                        color: context.muted,
                      ),
                    ),
                    IconButton(
                      tooltip: '删除这条记录',
                      onPressed: widget.onRemove,
                      icon: Icon(
                        Icons.close_rounded,
                        size: 19,
                        color: context.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ShelfEmptyCard extends StatelessWidget {
  const ShelfEmptyCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            colors.surfaceContainerLow,
            colors.primaryContainer.withValues(alpha: dark ? .14 : .22),
          ],
        ),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .25)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: colors.primaryContainer.withValues(alpha: .85),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 28, color: colors.onPrimaryContainer),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: context.muted,
              ),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                shape: const StadiumBorder(),
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 20),
              ),
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

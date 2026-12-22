import 'dart:math' show max;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'bangumi.dart';
import 'catalog.dart';
import 'library.dart';
import 'posters.dart';
import 'theme.dart';

enum HomeTab { library, calendar, ranking }

class HomeSearchBar extends StatelessWidget {
  const HomeSearchBar({
    super.key,
    required this.controller,
    required this.sourceCount,
    required this.onSubmit,
    required this.onSources,
  });

  final TextEditingController controller;
  final int sourceCount;
  final ValueChanged<String> onSubmit;
  final VoidCallback onSources;

  @override
  Widget build(BuildContext context) {
    final colors = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: .35),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
        child: Row(
          children: [
            Icon(Icons.search_rounded, size: 20, color: context.muted),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: controller,
                textInputAction: TextInputAction.search,
                onSubmitted: onSubmit,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: '搜索影视、番剧或本地视频…',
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
            const SizedBox(width: 6),
            Material(
              color: colors.surfaceContainerHigh.withValues(alpha: .75),
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onSources,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Text(
                    sourceCount > 0 ? '$sourceCount 源' : '导入来源',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: sourceCount > 0 ? context.muted : context.mint,
                    ),
                  ),
                ),
              ),
            ),
          ],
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
    this.recent = const [],
    this.onSelectRecent,
  });

  final Watch? resume;
  final bool hasSources;
  final VoidCallback onResume;
  final VoidCallback onDetails;
  final VoidCallback onOpenFile;
  final VoidCallback onSecondaryEmpty;
  final List<Watch> recent;
  final ValueChanged<Watch>? onSelectRecent;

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
    final colors = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scrim = colors.surfaceContainerHigh;
    final progress = w == null
        ? 0.0
        : (w.position.inMilliseconds / max(1, w.duration.inMilliseconds)).clamp(
            0.0,
            1.0,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: LayoutBuilder(
            builder: (context, box) {
              final compact = box.maxWidth < 540;
              return Stack(
                children: [
                  Positioned.fill(
                    child: ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                      child: Transform.scale(
                        scale: 1.18,
                        child: PosterBackdrop(
                          seed,
                          cover: cover,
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
                            scrim.withValues(alpha: dark ? .94 : .95),
                            scrim.withValues(alpha: dark ? .82 : .84),
                            scrim.withValues(alpha: dark ? .52 : .50),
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
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 9,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colors.primaryContainer
                                                .withValues(alpha: .88),
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                          child: Text(
                                            w.line.label,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: colors.onPrimaryContainer,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          w.line.local
                                              ? '本地文件'
                                              : w.line.sourceName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: context.muted,
                                          ),
                                        ),
                                      ],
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
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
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
                                        backgroundColor: colors.onSurface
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
                              Text(
                                '开始看一部喜欢的作品',
                                style: TextStyle(
                                  fontSize: compact ? 20 : 24,
                                  fontWeight: FontWeight.bold,
                                  height: 1.25,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '在上方搜索影视或番剧，也可以直接打开本地视频文件。',
                                style: TextStyle(
                                  color: context.muted,
                                  fontSize: 13.5,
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
                                      minimumSize: const Size(0, 42),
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
                                      minimumSize: const Size(0, 42),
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
        ),
        if (w != null && recent.length > 1 && onSelectRecent != null) ...[
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final item in recent) ...[
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      selected: item.line.work == w.line.work,
                      showCheckmark: false,
                      label: Text(
                        '${item.line.title} · ${item.line.label}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onSelected: (_) => onSelectRecent!(item),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class HomeFeedBar extends StatelessWidget {
  const HomeFeedBar({
    super.key,
    required this.tab,
    required this.onSelect,
    this.libraryCount = 0,
    this.weekday = 1,
    this.today = 1,
    this.onWeekday,
    this.onOpenFile,
    this.onImportSource,
    this.onOpenDiscovery,
  });

  final HomeTab tab;
  final ValueChanged<HomeTab> onSelect;
  final int libraryCount;
  final int weekday;
  final int today;
  final ValueChanged<int>? onWeekday;
  final VoidCallback? onOpenFile;
  final VoidCallback? onImportSource;
  final VoidCallback? onOpenDiscovery;

  static const _days = ['一', '二', '三', '四', '五', '六', '日'];

  @override
  Widget build(BuildContext context) {
    final colors = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 12),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (value, label) in [
                    (
                      HomeTab.library,
                      libraryCount > 0 ? '我的片库 ($libraryCount)' : '我的片库',
                    ),
                    (HomeTab.calendar, '今日放送'),
                    (HomeTab.ranking, '热门排行'),
                  ])
                    _FeedTabChip(
                      label: label,
                      selected: tab == value,
                      onTap: () => onSelect(value),
                    ),
                ],
              ),
            ),
          ),
          if (tab == HomeTab.library && libraryCount > 0)
            Wrap(
              spacing: 4,
              children: [
                if (onOpenFile != null)
                  TextButton.icon(
                    onPressed: onOpenFile,
                    icon: const Icon(Icons.folder_open_rounded, size: 17),
                    label: const Text('打开文件'),
                  ),
                if (onImportSource != null)
                  TextButton.icon(
                    onPressed: onImportSource,
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('添加来源'),
                  ),
              ],
            )
          else if (tab == HomeTab.calendar)
            Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (var d = 1; d <= 7; d++)
                  _DayPill(
                    label: _days[d - 1],
                    selected: weekday == d,
                    today: today == d,
                    onTap: () => onWeekday?.call(d),
                  ),
                if (onOpenDiscovery != null)
                  TextButton(
                    onPressed: onOpenDiscovery,
                    child: const Text('完整时间表'),
                  ),
              ],
            )
          else if (tab == HomeTab.ranking && onOpenDiscovery != null)
            TextButton(
              onPressed: onOpenDiscovery,
              child: const Text('完整榜单'),
            ),
        ],
      ),
    );
  }
}

class _FeedTabChip extends StatelessWidget {
  const _FeedTabChip({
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
    return Material(
      color: selected ? colors.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(11),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: selected ? colors.onPrimary : context.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _DayPill extends StatelessWidget {
  const _DayPill({
    required this.label,
    required this.selected,
    required this.today,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool today;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.palette;
    return Semantics(
      label: '星期$label${today ? ' 今天' : ''}',
      selected: selected,
      button: true,
      child: Material(
        color: selected ? colors.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected || today
                    ? FontWeight.w700
                    : FontWeight.w500,
                color: selected
                    ? colors.onSecondaryContainer
                    : today
                    ? context.mint
                    : context.muted,
              ),
            ),
          ),
        ),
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
    padding: const EdgeInsets.only(top: 18, bottom: 10),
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
                  fontSize: 17,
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

import 'dart:math' show max;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'bangumi.dart';
import 'placeholder_card.dart';
import 'posters.dart';
import 'theme.dart';

class DetailsHero extends StatelessWidget {
  const DetailsHero({
    super.key,
    required this.seed,
    required this.title,
    required this.actions,
    this.original = '',
    this.cover = '',
    this.online = false,
    this.date = '',
    this.metaLabel = '',
    this.metaValue = '',
    this.score = 0,
    this.ratingTotal = 0,
    this.rank = 0,
    this.episodes = 0,
    this.ratingCounts = const [],
  });

  final int seed;
  final String title;
  final String original;
  final String cover;
  final bool online;
  final String date;
  final String metaLabel;
  final String metaValue;
  final double score;
  final int ratingTotal;
  final int rank;
  final int episodes;
  final List<int> ratingCounts;
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surface = context.paper;
    final topPadding = MediaQuery.paddingOf(context).top + kToolbarHeight + 8;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 720;
        final compact = box.maxWidth < 520;
        final showHistogram = wide && ratingCounts.length == 10;
        return Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: ClipRect(
                  child: ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(
                      sigmaX: cover.isNotEmpty ? 28 : 18,
                      sigmaY: cover.isNotEmpty ? 28 : 18,
                    ),
                    child: Transform.scale(
                      scale: 1.12,
                      child: cover.isNotEmpty
                          ? Image.network(
                              cover,
                              fit: BoxFit.cover,
                              cacheWidth: 180,
                              filterQuality: FilterQuality.low,
                              errorBuilder: (_, _, _) => PosterPlaceholder(
                                variant: seed,
                                portrait: false,
                                title: title,
                              ),
                            )
                          : PosterPlaceholder(
                              variant: seed,
                              portrait: false,
                              title: title,
                            ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      surface.withValues(alpha: dark ? .36 : .48),
                      surface.withValues(alpha: dark ? .70 : .78),
                      surface,
                    ],
                    stops: const [0, .64, 1],
                  ),
                ),
              ),
            ),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 980),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    compact ? 16 : 24,
                    topPadding,
                    compact ? 16 : 24,
                    20,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 22 : 26,
                          fontWeight: FontWeight.bold,
                          height: 1.25,
                        ),
                      ),
                      if (original.isNotEmpty && original != title)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            original,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: context.muted,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      const SizedBox(height: 16),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: compact ? 108 : 148,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x44000000),
                                    blurRadius: 16,
                                    offset: Offset(0, 8),
                                  ),
                                ],
                              ),
                              child: Poster(
                                seed,
                                cover: cover,
                                online: online,
                                title: title,
                              ),
                            ),
                          ),
                          SizedBox(width: compact ? 14 : 22),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (date.isNotEmpty) ...[
                                  Text(
                                    '放送开始:',
                                    style: TextStyle(
                                      color: context.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    date,
                                    style: TextStyle(
                                      color: context.mint,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ] else if (metaValue.isNotEmpty) ...[
                                  Text(
                                    metaLabel,
                                    style: TextStyle(
                                      color: context.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    metaValue,
                                    style: TextStyle(
                                      color: context.mint,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                if (score > 0) ...[
                                  Text(
                                    ratingTotal > 0
                                        ? '$ratingTotal 人评分:'
                                        : '评分:',
                                    style: TextStyle(
                                      color: context.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Wrap(
                                    spacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        score.toStringAsFixed(1),
                                        style: TextStyle(
                                          color: context.mint,
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      _StarRow(score),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                if (rank > 0) ...[
                                  Text(
                                    'Bangumi Ranked:',
                                    style: TextStyle(
                                      color: context.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '#$rank',
                                    style: TextStyle(
                                      color: context.mint,
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ] else if (episodes > 0) ...[
                                  Text(
                                    '共 $episodes 集',
                                    style: TextStyle(
                                      color: context.muted,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                if (!compact) ...[
                                  const SizedBox(height: 4),
                                  actions,
                                ],
                              ],
                            ),
                          ),
                          if (showHistogram) ...[
                            const SizedBox(width: 24),
                            SizedBox(
                              width: 268,
                              child: RatingHistogram(ratingCounts),
                            ),
                          ],
                        ],
                      ),
                      if (compact) ...[const SizedBox(height: 14), actions],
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

class _StarRow extends StatelessWidget {
  const _StarRow(this.score);
  final double score;

  @override
  Widget build(BuildContext context) {
    final stars = (score / 2).clamp(0.0, 5.0);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 5; i++)
          Icon(
            stars >= i + 0.85
                ? Icons.star_rounded
                : stars >= i + 0.35
                ? Icons.star_half_rounded
                : Icons.star_outline_rounded,
            size: 16,
            color: stars >= i + 0.35
                ? context.mint
                : context.muted.withValues(alpha: .55),
          ),
      ],
    );
  }
}

class RatingHistogram extends StatelessWidget {
  const RatingHistogram(this.counts, {super.key});
  final List<int> counts;

  @override
  Widget build(BuildContext context) {
    if (counts.length != 10) return const SizedBox.shrink();
    final peak = counts.fold<int>(1, max);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final barColor = context.palette.onSurface.withValues(
      alpha: dark ? .36 : .24,
    );
    final peakColor = context.mint.withValues(alpha: dark ? .72 : .65);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('评分透视:', style: TextStyle(color: context.muted, fontSize: 13)),
        const SizedBox(height: 12),
        SizedBox(
          height: 126,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 10; i++)
                Expanded(
                  child: Tooltip(
                    message: '${i + 1} 分 · ${counts[i]} 人',
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Container(
                          width: 14,
                          height: max(5.0, (counts[i] / peak) * 96.0),
                          decoration: BoxDecoration(
                            color: counts[i] == peak && counts[i] > 0
                                ? peakColor
                                : barColor,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${i + 1}',
                          style: TextStyle(color: context.muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class DetailsTabStrip extends StatelessWidget {
  const DetailsTabStrip({
    super.key,
    required this.tabs,
    required this.index,
    required this.onChanged,
  });

  final List<String> tabs;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < tabs.length; i++)
            InkWell(
              onTap: () => onChanged(i),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tabs[i],
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: i == index
                            ? FontWeight.w600
                            : FontWeight.normal,
                        color: i == index
                            ? context.palette.onSurface
                            : context.muted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: i == index ? 22 : 0,
                      height: 3,
                      decoration: BoxDecoration(
                        color: context.mint,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class SubjectOverview extends StatefulWidget {
  const SubjectOverview(
    this.subject, {
    super.key,
    required this.id,
    this.loading = false,
    this.offline = false,
    this.onRetry,
  });

  final Subject? subject;
  final int id;
  final bool loading;
  final bool offline;
  final VoidCallback? onRetry;

  @override
  State<SubjectOverview> createState() => _SubjectOverviewState();
}

class _SubjectOverviewState extends State<SubjectOverview> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.subject;
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 680;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.loading)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: LinearProgressIndicator(),
              ),
            if (widget.offline && !widget.loading && widget.onRetry != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextButton.icon(
                  onPressed: widget.onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('详情更新失败 · 重试'),
                ),
              ),
            if (s != null && s.summary.isNotEmpty) ...[
              const Section('简介'),
              Text(
                s.summary,
                maxLines: expanded ? null : 5,
                overflow: expanded
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, height: 1.7),
              ),
              if (s.summary.length > 65)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => setState(() => expanded = !expanded),
                    child: Text(expanded ? '收起简介' : '展开简介'),
                  ),
                ),
            ],
            if (s != null && s.tags.isNotEmpty) ...[
              const Section('标签'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tag in s.tags)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: context.palette.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: context.palette.outlineVariant.withValues(
                            alpha: .6,
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(tag.name, style: const TextStyle(fontSize: 13)),
                          if (tag.count > 0) ...[
                            const SizedBox(width: 6),
                            Text(
                              '${tag.count}',
                              style: TextStyle(
                                fontSize: 12,
                                color: context.muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ],
            if (compact && s != null && s.ratingCounts.length == 10) ...[
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: context.palette.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: RatingHistogram(s.ratingCounts),
              ),
            ],
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                'Bangumi  ·  #${widget.id}',
                style: TextStyle(color: context.muted, fontSize: 12),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _TabStateCard extends StatelessWidget {
  const _TabStateCard({
    required this.loading,
    required this.failed,
    required this.empty,
    required this.emptyText,
    required this.onRetry,
    required this.child,
  });

  final bool loading;
  final bool failed;
  final bool empty;
  final String emptyText;
  final VoidCallback onRetry;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (failed) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('加载失败，请检查网络后重试', style: TextStyle(color: context.muted)),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (empty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: Text(emptyText, style: TextStyle(color: context.muted)),
        ),
      );
    }
    return child;
  }
}

class SubjectCommentsView extends StatelessWidget {
  const SubjectCommentsView({
    super.key,
    required this.comments,
    required this.loading,
    required this.loadingMore,
    required this.hasMore,
    required this.failed,
    required this.onRetry,
    required this.onLoadMore,
  });

  final List<SubjectComment> comments;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final bool failed;
  final VoidCallback onRetry;
  final VoidCallback onLoadMore;

  String _formatDate(DateTime? dt) {
    if (dt == null) return '';
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  @override
  Widget build(BuildContext context) => _TabStateCard(
    loading: loading,
    failed: failed && comments.isEmpty,
    empty: comments.isEmpty,
    emptyText: '暂无公开吐槽',
    onRetry: onRetry,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        for (final item in comments)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: context.palette.surfaceContainerLow,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _BgmAvatar(url: item.avatar, label: item.userName),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.userName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                              ),
                            ),
                            if (_formatDate(item.updatedAt).isNotEmpty)
                              Text(
                                _formatDate(item.updatedAt),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: context.muted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (item.rate > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: context.palette.primaryContainer.withValues(
                              alpha: .65,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '★ ${item.rate}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: context.mint,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    item.comment,
                    style: const TextStyle(fontSize: 14, height: 1.55),
                  ),
                ],
              ),
            ),
          ),
        if (loadingMore)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            ),
          )
        else if (hasMore)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Center(
              child: OutlinedButton(
                onPressed: onLoadMore,
                child: const Text('加载更多吐槽'),
              ),
            ),
          ),
      ],
    ),
  );
}

class SubjectCharactersView extends StatelessWidget {
  const SubjectCharactersView({
    super.key,
    required this.characters,
    required this.loading,
    required this.failed,
    required this.onRetry,
  });

  final List<SubjectCharacter> characters;
  final bool loading;
  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => _TabStateCard(
    loading: loading,
    failed: failed,
    empty: characters.isEmpty,
    emptyText: '暂无角色信息',
    onRetry: onRetry,
    child: LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 780
            ? 3
            : box.maxWidth >= 480
            ? 2
            : 1;
        final gap = 10.0;
        final width = (box.maxWidth - gap * (cols - 1)) / cols;
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final c in characters)
                SizedBox(
                  width: width,
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: context.palette.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox(
                            width: 52,
                            height: 64,
                            child: c.image.isNotEmpty
                                ? Image.network(
                                    c.image,
                                    fit: BoxFit.cover,
                                    cacheWidth: 128,
                                    errorBuilder: (_, _, _) =>
                                        PosterPlaceholder(
                                          variant: c.id,
                                          title: c.name,
                                        ),
                                  )
                                : PosterPlaceholder(
                                    variant: c.id,
                                    title: c.name,
                                  ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      c.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                  if (c.relation.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.relation == '主角'
                                            ? context.palette.primaryContainer
                                                  .withValues(alpha: .75)
                                            : context
                                                  .palette
                                                  .surfaceContainerHigh,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        c.relation,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: c.relation == '主角'
                                              ? context.mint
                                              : context.muted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              if (c.actors.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Text(
                                  'CV: ${c.actors.join(' / ')}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: context.muted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

class SubjectRelationsView extends StatelessWidget {
  const SubjectRelationsView({
    super.key,
    required this.relations,
    required this.loading,
    required this.failed,
    required this.onRetry,
    required this.onOpenAnime,
  });

  final List<SubjectRelation> relations;
  final bool loading;
  final bool failed;
  final VoidCallback onRetry;
  final ValueChanged<SubjectRelation> onOpenAnime;

  @override
  Widget build(BuildContext context) => _TabStateCard(
    loading: loading,
    failed: failed,
    empty: relations.isEmpty,
    emptyText: '暂无关联作品',
    onRetry: onRetry,
    child: LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 780
            ? 3
            : box.maxWidth >= 480
            ? 2
            : 1;
        final gap = 10.0;
        final width = (box.maxWidth - gap * (cols - 1)) / cols;
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final r in relations)
                SizedBox(
                  width: width,
                  child: Material(
                    color: context.palette.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: r.isAnime ? () => onOpenAnime(r) : null,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 52,
                              child: Poster(
                                r.id,
                                cover: r.image,
                                online: true,
                                title: r.title,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (r.relation.isNotEmpty)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: r.isAnime
                                            ? context.palette.primaryContainer
                                                  .withValues(alpha: .72)
                                            : context
                                                  .palette
                                                  .surfaceContainerHigh,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        r.relation,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: r.isAnime
                                              ? context.mint
                                              : context.muted,
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 5),
                                  Text(
                                    r.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (r.isAnime)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 3),
                                      child: Text(
                                        '点击查看动画详情',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: context.mint,
                                        ),
                                      ),
                                    ),
                                ],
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
        );
      },
    ),
  );
}

class SubjectStaffView extends StatelessWidget {
  const SubjectStaffView({
    super.key,
    required this.persons,
    required this.loading,
    required this.failed,
    required this.onRetry,
  });

  final List<SubjectPerson> persons;
  final bool loading;
  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => _TabStateCard(
    loading: loading,
    failed: failed,
    empty: persons.isEmpty,
    emptyText: '暂无制作人员信息',
    onRetry: onRetry,
    child: LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 780
            ? 3
            : box.maxWidth >= 480
            ? 2
            : 1;
        final gap = 10.0;
        final width = (box.maxWidth - gap * (cols - 1)) / cols;
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final p in persons)
                SizedBox(
                  width: width,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: context.palette.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        _BgmAvatar(url: p.image, label: p.name, radius: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                p.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13.5,
                                ),
                              ),
                              if (p.relation.isNotEmpty)
                                Text(
                                  p.relation,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: context.muted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

class _BgmAvatar extends StatelessWidget {
  const _BgmAvatar({required this.url, required this.label, this.radius = 16});

  final String url;
  final String label;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final trimmed = label.trim();
    final glyph = trimmed.isEmpty
        ? '?'
        : String.fromCharCode(trimmed.runes.first).toUpperCase();
    return ClipOval(
      child: SizedBox.square(
        dimension: radius * 2,
        child: url.isNotEmpty
            ? Image.network(
                url,
                fit: BoxFit.cover,
                cacheWidth: 96,
                errorBuilder: (_, _, _) => CircleAvatar(
                  radius: radius,
                  backgroundColor: context.palette.primaryContainer,
                  child: Text(
                    glyph,
                    style: TextStyle(
                      fontSize: radius * .72,
                      fontWeight: FontWeight.w600,
                      color: context.palette.onPrimaryContainer,
                    ),
                  ),
                ),
              )
            : CircleAvatar(
                radius: radius,
                backgroundColor: context.palette.primaryContainer,
                child: Text(
                  glyph,
                  style: TextStyle(
                    fontSize: radius * .72,
                    fontWeight: FontWeight.w600,
                    color: context.palette.onPrimaryContainer,
                  ),
                ),
              ),
      ),
    );
  }
}

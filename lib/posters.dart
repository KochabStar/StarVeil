import 'dart:math' show max, min;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 按行延迟构建，行高随本行最长的标题和附加信息变化。
class PosterList extends StatelessWidget {
  const PosterList({
    super.key,
    this.controller,
    this.large = false,
    required this.header,
    required this.itemCount,
    required this.itemBuilder,
  });

  final ScrollController? controller;
  final bool large;
  final List<Widget> header;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= 600;
      final inset = wide ? 24.0 : 12.0;
      final gap = wide ? 14.0 : 8.0;
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final available = max(0.0, box.maxWidth - inset * 2);
      final target =
          (wide ? 148 : 108) * (large ? 1.35 : 1) * scale.clamp(1.0, 2.0);
      final columns = ((available + gap) / target).floor().clamp(
        1,
        wide ? 7 : 4,
      );
      final width = (available - gap * (columns - 1)) / columns;
      final rows = (itemCount / columns).ceil();
      return ListView.builder(
        controller: controller,
        padding: EdgeInsets.fromLTRB(inset, 4, inset, 28),
        itemCount: header.length + rows,
        itemBuilder: (context, index) {
          if (index < header.length) return header[index];
          final start = (index - header.length) * columns;
          final end = min(start + columns, itemCount);
          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = start; i < end; i++) ...[
                  if (i > start) SizedBox(width: gap),
                  SizedBox(width: width, child: itemBuilder(context, i)),
                ],
              ],
            ),
          );
        },
      );
    },
  );
}

class PosterCard extends StatefulWidget {
  const PosterCard({
    super.key,
    required this.title,
    required this.poster,
    required this.subtitle,
    required this.onTap,
    this.onPlay,
    this.badge,
    this.progress,
  });
  final String title;
  final Poster poster;
  final Widget subtitle;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final String? badge;
  final double? progress;

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    final borderColor = hovered
        ? context.mint.withValues(alpha: .65)
        : context.palette.outlineVariant.withValues(alpha: .22);
    return MouseRegion(
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          color: context.panel,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            onLongPress: widget.onPlay,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(
                  children: [
                    ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(13),
                      ),
                      child: AnimatedScale(
                        scale: hovered ? 1.03 : 1.0,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        child: widget.poster,
                      ),
                    ),
                    if (widget.badge != null)
                      Positioned(
                        top: 7,
                        left: 7,
                        right: 7,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xd9152217),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              child: Text(
                                widget.badge!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (widget.progress case final value?
                        when value > 0 && value < 1)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: value.clamp(0.0, 1.0),
                          minHeight: 3.5,
                          backgroundColor: Colors.black45,
                          valueColor: AlwaysStoppedAnimation(context.mint),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 3),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight:
                          MediaQuery.textScalerOf(context).scale(13.5) * 2.65,
                    ),
                    child: Text(
                      widget.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        height: 1.32,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(fontSize: 11.5, color: context.muted),
                    child: widget.subtitle,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class Poster extends StatelessWidget {
  const Poster(this.variant, {super.key, this.cover = '', this.online = false});
  final int variant;
  final String cover;
  final bool online;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: AspectRatio(
      aspectRatio: .7,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: Coast(variant, portrait: true)),
          if (cover.isNotEmpty)
            Image(
              image: online
                  ? ResizeImage(NetworkImage(cover), width: 420)
                  : _CachedCover(cover),
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
        ],
      ),
    ),
  );
}

/// 首页、片库与本机搜索只能复用用户浏览 Bangumi 时已请求的封面。
class _CachedCover extends ResizeImage {
  _CachedCover(String url) : super(NetworkImage(url), width: 420);

  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    ResizeImageKey key,
    ImageErrorListener handleError,
  ) {
    if (PaintingBinding.instance.imageCache.containsKey(key)) {
      super.resolveStreamForKey(configuration, stream, key, handleError);
    }
  }
}

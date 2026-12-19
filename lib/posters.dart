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

class PosterCard extends StatelessWidget {
  const PosterCard({
    super.key,
    required this.title,
    required this.poster,
    required this.subtitle,
    required this.onTap,
    this.onPlay,
    this.badge,
  });
  final String title;
  final Poster poster;
  final Widget subtitle;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final String? badge;

  @override
  Widget build(BuildContext context) => Material(
    color: context.panel,
    clipBehavior: Clip.antiAlias,
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      onTap: onTap,
      onLongPress: onPlay,
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              poster,
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 6, 5, 3),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: MediaQuery.textScalerOf(context).scale(14) * 2.7,
                  ),
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 0, 5, 7),
                child: DefaultTextStyle.merge(
                  style: TextStyle(fontSize: 12, color: context.muted),
                  child: subtitle,
                ),
              ),
            ],
          ),
          if (badge != null)
            Positioned(
              top: 6,
              left: 6,
              right: 6,
              child: Align(
                alignment: Alignment.centerLeft,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xcf18261a),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    child: Text(
                      badge!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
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

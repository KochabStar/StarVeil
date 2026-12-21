import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

enum PosterPlaceholderStyle {
  skeleton('极简骨架', '柔和质感骨架卡片，加载清爽无干扰'),
  aurora('极光柔光', '低饱和氛围极光渐变，随作品自动配色'),
  monogram('标题字标', '片名首字水印搭配暗调渐变，无封面也易分辨'),
  minimal('纯色留白', '类似 Kazumi 的安静纯色留白占位'),
  coast('经典海景', 'StarVeil 经典手绘海岸与列车插画'),
  custom('自定义图片', '选择一张本地图片作为空白与加载封面');

  const PosterPlaceholderStyle(this.label, this.description);

  final String label;
  final String description;

  static PosterPlaceholderStyle parse(Object? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return PosterPlaceholderStyle.skeleton;
  }
}

class PosterPlaceholderScope extends InheritedWidget {
  const PosterPlaceholderScope({
    super.key,
    required this.style,
    required this.customImagePath,
    required super.child,
  });

  final PosterPlaceholderStyle style;
  final String customImagePath;

  static PosterPlaceholderScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PosterPlaceholderScope>();

  @override
  bool updateShouldNotify(PosterPlaceholderScope oldWidget) =>
      style != oldWidget.style || customImagePath != oldWidget.customImagePath;
}

class PosterPlaceholder extends StatelessWidget {
  const PosterPlaceholder({
    super.key,
    required this.variant,
    this.portrait = true,
    this.title = '',
    this.style,
    this.customImagePath,
  });

  final int variant;
  final bool portrait;
  final String title;
  final PosterPlaceholderStyle? style;
  final String? customImagePath;

  @override
  Widget build(BuildContext context) {
    final scope = PosterPlaceholderScope.maybeOf(context);
    final activeStyle =
        style ?? scope?.style ?? PosterPlaceholderStyle.skeleton;
    final path = customImagePath ?? scope?.customImagePath ?? '';
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch (activeStyle) {
      PosterPlaceholderStyle.skeleton => _SkeletonCard(
        variant: variant,
        portrait: portrait,
        dark: dark,
      ),
      PosterPlaceholderStyle.aurora => CustomPaint(
        painter: _AuroraPainter(variant, dark: dark),
      ),
      PosterPlaceholderStyle.monogram => _MonogramCard(
        variant: variant,
        title: title,
        portrait: portrait,
        dark: dark,
      ),
      PosterPlaceholderStyle.minimal => _MinimalCard(dark: dark),
      PosterPlaceholderStyle.coast => CustomPaint(
        painter: Coast(variant, portrait: portrait),
      ),
      PosterPlaceholderStyle.custom => _CustomImageCard(
        path: path,
        fallback: _SkeletonCard(
          variant: variant,
          portrait: portrait,
          dark: dark,
        ),
      ),
    };
  }
}

class _CustomImageCard extends StatelessWidget {
  const _CustomImageCard({required this.path, required this.fallback});

  final String path;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    if (path.isEmpty) return fallback;
    final file = File(path);
    if (!file.existsSync()) return fallback;
    return Image.file(
      file,
      fit: BoxFit.cover,
      cacheWidth: 420,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard({
    required this.variant,
    required this.portrait,
    required this.dark,
  });

  final int variant;
  final bool portrait;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final base = dark ? const Color(0xff1e241d) : const Color(0xffe7ede2);
    final highlight = dark ? const Color(0xff2a3328) : const Color(0xfff3f7ef);
    final bar = dark
        ? Colors.white.withValues(alpha: .07)
        : Colors.black.withValues(alpha: .06);
    final iconColor = context.palette.onSurfaceVariant.withValues(
      alpha: dark ? .22 : .24,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [base, highlight, base],
          stops: const [0, .48, 1],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < 80;
          return Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: Icon(
                  Icons.movie_filter_outlined,
                  size: compact ? 22 : (portrait ? 30 : 38),
                  color: iconColor,
                ),
              ),
              if (portrait && !compact && box.maxHeight > 120)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 14,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FractionallySizedBox(
                        widthFactor: .72,
                        child: Container(
                          height: 7,
                          decoration: BoxDecoration(
                            color: bar,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      FractionallySizedBox(
                        widthFactor: .46,
                        child: Container(
                          height: 6,
                          decoration: BoxDecoration(
                            color: bar,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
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

class _MinimalCard extends StatelessWidget {
  const _MinimalCard({required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    final fill = context.palette.onInverseSurface.withValues(
      alpha: dark ? .52 : .72,
    );
    return ColoredBox(
      color: fill,
      child: Center(
        child: Icon(
          Icons.auto_awesome_outlined,
          size: 24,
          color: context.muted.withValues(alpha: .28),
        ),
      ),
    );
  }
}

class _MonogramCard extends StatelessWidget {
  const _MonogramCard({
    required this.variant,
    required this.title,
    required this.portrait,
    required this.dark,
  });

  final int variant;
  final String title;
  final bool portrait;
  final bool dark;

  static const _darkPalettes = [
    (Color(0xff1b2c22), Color(0xff2d4a36), Color(0xffa1d39b)),
    (Color(0xff1c2633), Color(0xff2c3f57), Color(0xff9dc4ef)),
    (Color(0xff2c2131), Color(0xff46334f), Color(0xffd7b2eb)),
    (Color(0xff2e241d), Color(0xff4d392a), Color(0xffefc299)),
    (Color(0xff192c2e), Color(0xff28494c), Color(0xff9ad9dc)),
    (Color(0xff2d2027), Color(0xff4b313e), Color(0xffeeb0c8)),
  ];

  static const _lightPalettes = [
    (Color(0xffe4f0e1), Color(0xffcde3c8), Color(0xff2a5a35)),
    (Color(0xffe3edf7), Color(0xffcbdcf0), Color(0xff264e78)),
    (Color(0xffefe6f5), Color(0xffdfd0eb), Color(0xff5b3773)),
    (Color(0xfff5eadf), Color(0xffebd7c3), Color(0xff784c24)),
    (Color(0xffe1f2f3), Color(0xffc9e4e6), Color(0xff1f5b60)),
    (Color(0xfff5e5ec), Color(0xffead0dc), Color(0xff783353)),
  ];

  String _glyph() {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return 'SV';
    final it = trimmed.runes.iterator;
    if (!it.moveNext()) return 'SV';
    return String.fromCharCode(it.current).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final palettes = dark ? _darkPalettes : _lightPalettes;
    final (start, end, accent) = palettes[variant.abs() % palettes.length];
    final glyph = _glyph();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [start, end],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final fontSize = (min(box.maxWidth, box.maxHeight) * .36).clamp(
            18.0,
            52.0,
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                right: -box.maxWidth * .18,
                bottom: -box.maxHeight * .12,
                child: Container(
                  width: box.maxWidth * .72,
                  height: box.maxWidth * .72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent.withValues(alpha: dark ? .09 : .12),
                  ),
                ),
              ),
              Center(
                child: Text(
                  glyph,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w700,
                    letterSpacing: glyph.length > 1 ? 1.5 : 0,
                    color: accent.withValues(alpha: dark ? .78 : .72),
                  ),
                ),
              ),
              if (portrait && box.maxWidth >= 90)
                Positioned(
                  left: 10,
                  top: 10,
                  child: Container(
                    width: 18,
                    height: 3,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: .42),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _AuroraPainter extends CustomPainter {
  const _AuroraPainter(this.variant, {required this.dark});

  final int variant;
  final bool dark;

  static const _darkSets = [
    [Color(0xff131c15), Color(0xff2c6b45), Color(0xff1d4f59), Color(0xff426b36)],
    [Color(0xff121926), Color(0xff2b5485), Color(0xff4c3673), Color(0xff21646e)],
    [Color(0xff1e1624), Color(0xff6b3a66), Color(0xff334b78), Color(0xff7d5442)],
    [Color(0xff18201e), Color(0xff236966), Color(0xff3d6938), Color(0xff5e572b)],
    [Color(0xff211819), Color(0xff78433b), Color(0xff593556), Color(0xff3b5244)],
    [Color(0xff141c24), Color(0xff266173), Color(0xff3a4d7d), Color(0xff2e6b54)],
  ];

  static const _lightSets = [
    [Color(0xffedf4ea), Color(0xffb5dec0), Color(0xffb8dfe3), Color(0xffd7e8b8)],
    [Color(0xffebf1f8), Color(0xffb5d2f2), Color(0xffd2c2ed), Color(0xffb5e3e0)],
    [Color(0xfff4edf6), Color(0xffe6bddc), Color(0xffbfd0f0), Color(0xfff0d2bd)],
    [Color(0xffeaf4f1), Color(0xffb2e3dc), Color(0xffc9e6bd), Color(0xffebe2b5)],
    [Color(0xfff7eeec), Color(0xffedc2ba), Color(0xffdfc2e3), Color(0xffc6e0ce)],
    [Color(0xffebf3f7), Color(0xffb2dbe8), Color(0xffc5d2f0), Color(0xffb8e6d1)],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final sets = dark ? _darkSets : _lightSets;
    final colors = sets[variant.abs() % sets.length];
    final rect = Offset.zero & size;
    final paint = Paint()..color = colors[0];
    canvas.drawRect(rect, paint);

    final random = Random(variant);
    final blobs = [
      (
        Offset(
          size.width * (.15 + random.nextDouble() * .35),
          size.height * (.15 + random.nextDouble() * .3),
        ),
        max(size.width, size.height) * .78,
        colors[1],
      ),
      (
        Offset(
          size.width * (.55 + random.nextDouble() * .35),
          size.height * (.45 + random.nextDouble() * .4),
        ),
        max(size.width, size.height) * .72,
        colors[2],
      ),
      (
        Offset(
          size.width * (.2 + random.nextDouble() * .6),
          size.height * (.65 + random.nextDouble() * .25),
        ),
        max(size.width, size.height) * .62,
        colors[3],
      ),
    ];
    for (final (center, radius, color) in blobs) {
      paint.shader = RadialGradient(
        colors: [
          color.withValues(alpha: dark ? .58 : .65),
          color.withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_AuroraPainter oldDelegate) =>
      oldDelegate.variant != variant || oldDelegate.dark != dark;
}

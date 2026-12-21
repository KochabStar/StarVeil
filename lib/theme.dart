import 'dart:math';

import 'package:material_ui/material_ui.dart';

const mint = Color(0xff356842);
const appFonts = ['Microsoft YaHei UI', 'Microsoft YaHei', 'sans-serif'];

enum ThemeAccent {
  mint('森系薄荷', Color(0xff356842)),
  ocean('深海靛蓝', Color(0xff2c5ea8)),
  sakura('樱绯粉', Color(0xffb5486e)),
  amber('琥珀暖橙', Color(0xffb8661d)),
  violet('星夜紫罗兰', Color(0xff6b4ba8)),
  teal('青瓷青', Color(0xff1e7874));

  const ThemeAccent(this.label, this.seed);
  final String label;
  final Color seed;

  static ThemeAccent parse(Object? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return ThemeAccent.mint;
  }
}

extension StarColors on BuildContext {
  ColorScheme get palette => Theme.of(this).colorScheme;
  Color get mint => palette.primary;
  Color get softMint => palette.secondaryContainer;
  Color get muted => palette.onSurfaceVariant;
  Color get panel => palette.surfaceContainer;
  Color get paper => palette.surface;
  Color get amberInk => palette.brightness == Brightness.dark
      ? const Color(0xffffbf72)
      : const Color(0xff88510c);
}

ThemeData appTheme({
  bool dark = false,
  ThemeAccent accent = ThemeAccent.mint,
  bool oled = false,
}) {
  final seeded = ColorScheme.fromSeed(
    seedColor: accent.seed,
    brightness: dark ? Brightness.dark : Brightness.light,
  );
  var colors = accent == ThemeAccent.mint
      ? seeded.copyWith(
          primary: dark ? const Color(0xffa1d39b) : mint,
          onPrimary: dark ? const Color(0xff0b3810) : Colors.white,
          primaryContainer: dark
              ? const Color(0xff245128)
              : const Color(0xffbcebb5),
          onPrimaryContainer: dark
              ? const Color(0xffbcebb5)
              : const Color(0xff153a20),
          surface: dark ? const Color(0xff101410) : const Color(0xfff8faf3),
          onSurface: dark ? const Color(0xffe1e4db) : const Color(0xff191d18),
          onSurfaceVariant: dark
              ? const Color(0xffc2c9bd)
              : const Color(0xff565f55),
          surfaceContainerLow: dark
              ? const Color(0xff191e18)
              : const Color(0xfff1f5ed),
          surfaceContainer: dark
              ? const Color(0xff1d221c)
              : const Color(0xffeef2e9),
          surfaceContainerHigh: dark
              ? const Color(0xff272b25)
              : const Color(0xffe5eade),
          secondaryContainer: dark
              ? const Color(0xff3b4c39)
              : const Color(0xffd6ecd1),
          onSecondaryContainer: dark
              ? const Color(0xffd6e8cf)
              : const Color(0xff153a20),
          tertiaryContainer: dark
              ? const Color(0xff1e4c51)
              : const Color(0xffbcebef),
          onTertiaryContainer: dark
              ? const Color(0xffbaebef)
              : const Color(0xff00363b),
        )
      : seeded;
  if (dark && oled) {
    colors = colors.copyWith(
      surface: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: const Color(0xff0a0c0a),
      surfaceContainer: const Color(0xff0f120f),
      surfaceContainerHigh: const Color(0xff171b17),
      surfaceContainerHighest: const Color(0xff202520),
    );
  }
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: colors.surface,
    fontFamilyFallback: appFonts,
    appBarTheme: AppBarTheme(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surfaceContainer,
      indicatorColor: colors.secondaryContainer,
      height: 72,
      elevation: 0,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: colors.surfaceContainer,
      indicatorColor: colors.secondaryContainer,
      selectedIconTheme: IconThemeData(color: colors.primary),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide.none,
      backgroundColor: colors.surfaceContainer,
      selectedColor: colors.secondaryContainer,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceContainer,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide(color: colors.primary, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
  );
}

class Section extends StatelessWidget {
  const Section(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 12),
    child: Text(
      text,
      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
    ),
  );
}

class BannerArt extends StatelessWidget {
  const BannerArt({super.key, required this.child, this.color = 0});
  final Widget child;
  final int color;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(20),
    child: LayoutBuilder(
      builder: (_, box) {
        final compact = box.maxWidth < 580;
        final haze = Theme.of(context).brightness == Brightness.dark
            ? const Color(0xff203825)
            : const Color(0xffe7f2e1);
        return Stack(
          children: [
            Positioned.fill(child: CustomPaint(painter: Coast(color))),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: compact
                        ? Alignment.bottomCenter
                        : Alignment.centerLeft,
                    end: compact ? Alignment.topCenter : Alignment.centerRight,
                    colors: [haze, haze, haze.withValues(alpha: 0)],
                    stops: compact ? const [0, .62, .94] : const [0, .43, .78],
                  ),
                ),
              ),
            ),
            Padding(
              padding: compact
                  ? const EdgeInsets.fromLTRB(18, 100, 18, 18)
                  : const EdgeInsets.all(30),
              child: SizedBox(
                width: compact ? double.infinity : box.maxWidth * .47,
                child: child,
              ),
            ),
          ],
        );
      },
    ),
  );
}

class Coast extends CustomPainter {
  Coast(this.variant, {this.portrait = false});
  final int variant;
  final bool portrait;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final p = Paint();
    final w = size.width, h = size.height;
    final slim = w < 660;
    final random = Random(variant);
    final horizon =
        h *
        (portrait
            ? .48 + random.nextDouble() * .2
            : slim
            ? .38
            : .65);
    final colors = const [
      [
        Color(0xff172651),
        Color(0xffa96591),
        Color(0xffffb490),
        Color(0xff455782),
      ],
      [
        Color(0xff123351),
        Color(0xff338694),
        Color(0xffc0ebcb),
        Color(0xff276076),
      ],
      [
        Color(0xff261e4e),
        Color(0xff815c96),
        Color(0xffffb389),
        Color(0xff523961),
      ],
      [
        Color(0xff4c2437),
        Color(0xffdd6152),
        Color(0xffffdc93),
        Color(0xff904459),
      ],
      [
        Color(0xff062b55),
        Color(0xff408cc9),
        Color(0xffe1fcff),
        Color(0xff27629a),
      ],
      [
        Color(0xff093643),
        Color(0xff389a83),
        Color(0xffffe6ac),
        Color(0xff22585f),
      ],
    ][variant % 6];
    canvas.drawRect(
      Offset.zero & size,
      p
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [...colors, const Color(0xff0b111b)],
          stops: [0, horizon / h * .73, horizon / h, horizon / h + .02, 1],
        ).createShader(Offset.zero & size),
    );
    p.shader = null;
    for (var i = 0; i < (portrait ? 40 : 95); i++) {
      canvas.drawCircle(
        Offset(random.nextDouble() * w, random.nextDouble() * horizon * .8),
        random.nextDouble() * (portrait ? .9 : 1.35),
        p..color = const Color(0xaafff9f0),
      );
    }
    final center = Offset(
      w * (portrait ? .24 + random.nextDouble() * .52 : .76),
      horizon * (portrait ? .28 + random.nextDouble() * .4 : .61),
    );
    final r = portrait ? w * (.09 + random.nextDouble() * .14) : horizon * .31;
    canvas.drawCircle(
      center,
      r * 1.6,
      p
        ..shader = const RadialGradient(
          colors: [Color(0x99ffe1ad), Color(0x00ffd693)],
        ).createShader(Rect.fromCircle(center: center, radius: r * 1.6)),
    );
    p.shader = null;
    canvas.drawCircle(center, r, p..color = const Color(0xffffdb9e));
    for (var j = 0; j < 2; j++) {
      final path = Path()..moveTo(0, horizon);
      for (var i = 0; i <= 16; i++) {
        path.lineTo(
          w * i / 16,
          horizon *
              (1 -
                  (random.nextDouble() * .28 + .06) *
                      (j == 0 ? 1 : .64) *
                      min(1, (i - 16 * center.dx / w).abs() * .52)),
        );
      }
      path.lineTo(w, horizon);
      canvas.drawPath(
        path..close(),
        p..color = j == 0 ? colors.last : const Color(0xff112542),
      );
    }
    for (var i = 0; i < 50; i++) {
      final x = w * random.nextDouble();
      final y = horizon + random.nextDouble() * (h - horizon);
      canvas.drawLine(
        Offset(x, y),
        Offset(x + random.nextDouble() * min(60, w * .17), y),
        p..color = const Color(0x55ffd79a),
      );
    }
    final y = horizon + h * .14;
    void rect(double x, double y, double width, double height, Color c) =>
        canvas.drawRect(Rect.fromLTWH(x, y, width, height), p..color = c);
    const dark = Color(0xff0c1c30);
    if (portrait && variant % 4 != 0) {
      // 近岸剪影随作品变化，便于在没有封面的片库中区分条目。
      if (variant % 4 == 1) {
        final x = center.dx, base = h * .82;
        canvas.drawPath(
          Path()
            ..moveTo(x, base - h * .21)
            ..lineTo(x - w * .14, base - h * .02)
            ..lineTo(x, base - h * .02)
            ..close()
            ..moveTo(x + 2, base - h * .16)
            ..lineTo(x + w * .11, base - h * .02)
            ..lineTo(x + 2, base - h * .02)
            ..close(),
          p..color = const Color(0xffffe8bd),
        );
        canvas.drawPath(
          Path()
            ..moveTo(x - w * .18, base)
            ..lineTo(x + w * .16, base)
            ..lineTo(x + w * .1, base + h * .04)
            ..lineTo(x - w * .12, base + h * .04)
            ..close(),
          p..color = dark,
        );
      } else if (variant % 4 == 2) {
        for (var i = 0; i < 14; i++) {
          final x = w * i / 13;
          final height = h * (.08 + random.nextDouble() * .28);
          rect(x, h - height, w / 13 + 1, height, dark);
          for (var j = 1; j < height / 8; j++) {
            if (random.nextBool()) {
              rect(x + 2, h - j * 8, w / 32, 2, const Color(0xeaffca81));
            }
          }
        }
      } else {
        for (var i = 0; i < 10; i++) {
          final x = w * i / 9;
          final height = h * (.18 + random.nextDouble() * .38);
          canvas.drawPath(
            Path()
              ..moveTo(x, h - height)
              ..lineTo(x - height * .3, h)
              ..lineTo(x + height * .3, h)
              ..close(),
            p..color = dark,
          );
        }
      }
      return;
    }
    rect(0, y, w, 6, dark);
    for (double x = 0; x < w; x += 74) {
      rect(x, y, 6, h, dark);
    }
    final car = slim ? 51.0 : 88.0;
    for (var i = 0; i < 4; i++) {
      final x = w * .9 - car * (i + 1);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y - car * .31, car - 2, car * .31),
          const Radius.circular(5),
        ),
        p..color = dark,
      );
      for (var k = 0; k < 5; k++) {
        rect(
          x + car * (.07 + k * .18),
          y - car * .245,
          car * .13,
          car * .105,
          const Color(0xffffcb84),
        );
      }
    }
  }

  @override
  bool shouldRepaint(Coast oldDelegate) =>
      oldDelegate.variant != variant || oldDelegate.portrait != portrait;
}

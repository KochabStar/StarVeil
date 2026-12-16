import 'dart:math';

import 'package:material_ui/material_ui.dart';

const mint = Color(0xff8bf1d4),
    muted = Color(0xffb2c1d5),
    panel = Color(0xff172333),
    night = Color(0xff0b111b);
ThemeData appTheme() {
  final colors = ColorScheme.fromSeed(
    seedColor: mint,
    brightness: Brightness.dark,
  ).copyWith(primary: mint, onPrimary: const Color(0xff072923), surface: panel);
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: night,
    fontFamilyFallback: const [
      'Microsoft YaHei UI',
      'Microsoft YaHei',
      'sans-serif',
    ],
    appBarTheme: const AppBarTheme(
      backgroundColor: night,
      surfaceTintColor: Colors.transparent,
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: Color(0xff101b29),
      indicatorColor: Color(0xff234c49),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: panel,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
  );
}

class Section extends StatelessWidget {
  const Section(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 26, bottom: 14),
    child: Text(
      text,
      style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
    ),
  );
}

class BannerArt extends StatelessWidget {
  const BannerArt({super.key, required this.child, this.color = 0});
  final Widget child;
  final int color;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(24),
    child: LayoutBuilder(
      builder: (_, box) {
        final small = box.maxWidth < 660;
        return Stack(
          children: [
            Positioned.fill(child: CustomPaint(painter: Coast(color))),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: small
                        ? Alignment.bottomCenter
                        : Alignment.centerLeft,
                    end: small ? Alignment.topCenter : Alignment.centerRight,
                    colors: const [
                      Color(0xff071424),
                      Color(0xc0081728),
                      Color(0x00081728),
                    ],
                    stops: const [0, .39, .89],
                  ),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: small ? 354 : 366),
              child: Align(
                alignment: small ? Alignment.bottomLeft : Alignment.centerLeft,
                child: Padding(
                  padding: small
                      ? const EdgeInsets.fromLTRB(22, 125, 22, 24)
                      : const EdgeInsets.all(42),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 510),
                    child: child,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class Coast extends CustomPainter {
  Coast(this.variant);
  final int variant;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint();
    final w = size.width, h = size.height;
    final slim = w < 660;
    final horizon = h * (slim ? .38 : .65);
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
    ][variant % 3];
    canvas.drawRect(
      Offset.zero & size,
      p
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [...colors, night],
          stops: [0, horizon / h * .73, horizon / h, horizon / h + .02, 1],
        ).createShader(Offset.zero & size),
    );
    p.shader = null;
    final random = Random(74);
    for (var i = 0; i < 95; i++) {
      canvas.drawCircle(
        Offset(random.nextDouble() * w, random.nextDouble() * horizon * .8),
        random.nextDouble() * 1.35,
        p..color = const Color(0xaafff9f0),
      );
    }
    final center = Offset(w * .76, horizon * .61);
    final r = horizon * .31;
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
                      min(1, (i - 12).abs() * .52)),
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
        Offset(x + random.nextDouble() * 60, y),
        p..color = const Color(0x55ffd79a),
      );
    }
    final y = horizon + h * .14;
    void rect(double x, double y, double width, double height, Color c) =>
        canvas.drawRect(Rect.fromLTWH(x, y, width, height), p..color = c);
    const dark = Color(0xff0c1c30);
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
  bool shouldRepaint(Coast oldDelegate) => oldDelegate.variant != variant;
}

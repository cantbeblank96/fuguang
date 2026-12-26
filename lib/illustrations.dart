import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';

enum AlbumSample {
  lake('湖上日落'),
  monaLisa('蒙娜丽莎');

  const AlbumSample(this.title);
  final String title;
}

class SampleArt extends StatelessWidget {
  const SampleArt(this.sample, {super.key, this.view, this.cache});
  final AlbumSample sample;
  final ValueNotifier<Offset>? view;
  final LandscapeCache? cache;

  @override
  Widget build(BuildContext context) {
    if (sample == AlbumSample.lake) {
      return CustomPaint(painter: Lake(view, cache));
    }

    // The portrait extends past the bottom edge throughout the full travel.
    // Moving this layer never reveals a cutout in the landscape below it.
    final portrait = Align(
      alignment: Alignment.topCenter,
      child: FractionallySizedBox(
        widthFactor: .928,
        heightFactor: .928,
        child: Image.asset(
          'assets/samples/mona_lisa.webp',
          cacheWidth: view == null ? 480 : null,
          fit: BoxFit.fill,
          excludeFromSemantics: true,
        ),
      ),
    );
    Widget position(Offset v, Widget? child) => FractionalTranslation(
      translation: Offset(.012 - v.dx * .037, .084 - v.dy * .009),
      child: child,
    );
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(painter: TuscanValley(view, cache)),
          if (view == null)
            position(Offset.zero, portrait)
          else
            ValueListenableBuilder<Offset>(
              valueListenable: view!,
              builder: (_, v, child) => position(v, child),
              child: RepaintBoundary(child: portrait),
            ),
        ],
      ),
    );
  }
}

// Rasterize each depth band once per viewer. Limit texture height to the
// painted region and retain enough bleed for the full parallax travel.
class LandscapeCache {
  final _bands = <(ui.Image, Rect, double)>[];
  void dispose() {
    for (final (image, _, _) in _bands) {
      image.dispose();
    }
    _bands.clear();
  }

  void _paint(Canvas canvas, Offset v) {
    final paint = Paint()..filterQuality = FilterQuality.low;
    for (final (image, bounds, depth) in _bands) {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        bounds.shift(Offset(v.dx * depth, v.dy * depth * .7)),
        paint,
      );
    }
  }
}

class Lake extends _LandscapePainter {
  Lake([super.view, super.cache]);
  @override
  void _draw(_Artboard board) => board.lake();
}

class TuscanValley extends _LandscapePainter {
  TuscanValley([super.view, super.cache]);
  @override
  void _draw(_Artboard board) => board.valley();
}

abstract class _LandscapePainter extends CustomPainter {
  _LandscapePainter([this.view, this.cache]) : super(repaint: view);
  final LandscapeCache? cache;
  final ValueNotifier<Offset>? view;

  void _draw(_Artboard board);

  @override
  bool shouldRepaint(_LandscapePainter oldDelegate) =>
      oldDelegate.view != view || oldDelegate.cache != cache;

  @override
  void paint(Canvas canvas, Size size) {
    final v = view?.value ?? Offset.zero;
    final scale = math.max(size.width / 400, size.height / 500);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(
      (size.width - 400 * scale) / 2,
      (size.height - 500 * scale) / 2,
    );
    canvas.scale(scale);
    final bands = cache;
    if (bands == null || bands._bands.isEmpty) {
      _draw(_Artboard(canvas, v, bands));
    }
    bands?._paint(canvas, v);
    canvas.restore();
  }
}

// All scenes use the same 400 x 500 coordinates and the same signed depths.
// A still thumbnail draws directly. The viewer caches each layer once.
class _Artboard {
  _Artboard(this.canvas, this.v, this._cache) : c = canvas;
  final Canvas canvas;
  Canvas c;
  final Offset v;
  final LandscapeCache? _cache;
  final rng = math.Random(88);
  final p = Paint();

  void plane(double offset, double top, double bottom, void Function() draw) {
    if (_cache != null) {
      final bounds = Rect.fromLTRB(-32, top, 432, bottom);
      final recorder = ui.PictureRecorder();
      const density = 1.5;
      c = Canvas(recorder)
        ..scale(density)
        ..translate(-bounds.left, -bounds.top);
      draw();
      final picture = recorder.endRecording();
      c = canvas;
      try {
        _cache._bands.add((
          picture.toImageSync(
            (bounds.width * density).ceil(),
            (bounds.height * density).ceil(),
          ),
          bounds,
          offset,
        ));
      } finally {
        picture.dispose();
      }
      return;
    }
    c.save();
    c.translate(v.dx * offset, v.dy * offset * .7);
    draw();
    c.restore();
  }

  void wash(double y, double bottom, List<Color> colors) {
    final box = Rect.fromLTRB(-60, y, 460, bottom);
    c.drawRect(
      box,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ).createShader(box),
    );
  }

  void ridge(
    double offset,
    int color,
    List<double> heights, {
    double rough = 3,
  }) {
    plane(offset, 120, 358, () {
      final path = Path()..moveTo(-50, 355);
      final step = 500 / (heights.length - 1);
      double noise = 0;
      for (int x = 0; x < 500; x++) {
        final i = (x / step).floor();
        noise = noise * .84 + rough * (rng.nextDouble() - .5);
        final y = ui.lerpDouble(heights[i], heights[i + 1], (x / step) - i)!;
        path.lineTo(x - 50, y + noise);
      }
      c.drawPath(
        path
          ..lineTo(450, 355)
          ..close(),
        p..color = Color(color),
      );
    });
  }

  void lake() {
    plane(
      0,
      0,
      326,
      () => wash(-30, 325, const [
        Color(0xff85b9be),
        Color(0xffffdec0),
        Color(0xffffa677),
      ]),
    );
    plane(22, 80, 250, () {
      const sun = Offset(247, 168);
      c.drawCircle(
        sun,
        78,
        Paint()
          ..shader = ui.Gradient.radial(sun, 78, const [
            Color(0xffffedaf),
            Color(0x00ffedaf),
          ]),
      );
      c.drawCircle(sun, 37, p..color = const Color(0xfffff6d1));
      for (int i = 0; i < 42; i++) {
        final y = 90 + rng.nextDouble() * 121;
        final x = rng.nextDouble() * 510 - 55;
        c.drawOval(
          Rect.fromCenter(
            center: Offset(x, y),
            width: rng.nextDouble() * 115,
            height: rng.nextDouble() * 2.2,
          ),
          p..color = const Color(0x50fff5d9),
        );
      }
    });
    ridge(17, 0xffc99987, [
      192,
      218,
      177,
      203,
      153,
      184,
      179,
      213,
      228,
      193,
      207,
      176,
      208,
      187,
    ]);
    ridge(13, 0xff9e8684, [
      215,
      195,
      220,
      206,
      228,
      194,
      225,
      221,
      251,
      236,
      223,
      209,
      214,
    ]);
    ridge(10, 0xff667881, [200, 211, 232, 245, 240, 268, 253, 244, 212, 193]);
    ridge(7, 0xff3c626c, [218, 245, 249, 274, 282, 278, 267, 252, 247, 214]);
    ridge(4, 0xff224953, [
      239,
      262,
      275,
      293,
      298,
      296,
      285,
      263,
      251,
    ], rough: 5);
    plane(
      0,
      306,
      500,
      () => wash(307, 530, const [
        Color(0xfff9c797),
        Color(0xff78a2a1),
        Color(0xff144353),
      ]),
    );
    plane(5, 304, 500, () {
      for (int i = 0; i < 500; i++) {
        final y = 308 + rng.nextDouble() * 183;
        final x = rng.nextDouble() * 480 - 40;
        final bright = (x - 247).abs() < rng.nextDouble() * (y - 255) * .53;
        c.drawOval(
          Rect.fromCenter(
            center: Offset(x, y),
            width: rng.nextDouble() * 36 + 1,
            height: rng.nextDouble() * 1.8,
          ),
          p..color = Color(bright ? 0x99fff1ba : 0x35204a54),
        );
      }
    });
    plane(-4, 310, 376, () {
      p.color = const Color(0xff143745);
      c.drawPath(
        Path()
          ..moveTo(158, 362)
          ..lineTo(203, 362)
          ..lineTo(197, 367)
          ..lineTo(164, 367)
          ..close(),
        p,
      );
      c.drawLine(
        const Offset(179, 315),
        const Offset(179, 363),
        p..strokeWidth = 1.4,
      );
      c.drawPath(
        Path()
          ..moveTo(181, 317)
          ..lineTo(200, 359)
          ..lineTo(181, 358)
          ..close(),
        p..color = const Color(0xfffef2cf),
      );
      c.drawPath(
        Path()
          ..moveTo(177, 324)
          ..lineTo(161, 360)
          ..lineTo(177, 358)
          ..close(),
        p..color = const Color(0xffed8053),
      );
      c.drawOval(
        const Rect.fromLTWH(154, 370, 51, 2),
        p..color = const Color(0x88123443),
      );
    });
    plane(-11, 122, 160, () {
      for (final b in [
        const Offset(119, 143),
        const Offset(139, 132),
        const Offset(148, 151),
      ]) {
        c.drawPath(
          Path()
            ..moveTo(b.dx - 9, b.dy - 4)
            ..relativeQuadraticBezierTo(5, -1, 9, 4)
            ..relativeQuadraticBezierTo(3, -6, 9, -6)
            ..relativeQuadraticBezierTo(-6, 3, -9, 9)
            ..close(),
          p..color = const Color(0xff294853),
        );
      }
    });
    for (int layer = 0; layer < 2; layer++) {
      plane(layer == 0 ? -14 : -28, 120, 524, () {
        p.color = Color(layer == 0 ? 0xff174755 : 0xff0c3039);
        for (int i = 0; i < 130; i++) {
          final x = rng.nextDouble() * 510 - 55;
          final d = (x - 208).abs() / 200;
          final y = 497 - 100 * d * d + layer * 48;
          final h = (15 + rng.nextDouble() * 94) * (d * d + .19);
          c.drawRect(Rect.fromLTRB(x - 9, y, x + 9, 570), p);
          c.drawRect(
            Rect.fromLTRB(x - h * .016, y - h, x + h * .016, y + 3),
            p,
          );
          for (int j = 1; j < 14; j++) {
            final tip = y - h + j * h * .055;
            final w = h * (.024 + j * .009);
            c.drawPath(
              Path()
                ..moveTo(x, tip - h * .093)
                ..lineTo(x - w, tip + h * .15)
                ..lineTo(x, tip + h * .1)
                ..lineTo(x + w, tip + h * .15)
                ..close(),
              p,
            );
          }
        }
      });
    }
  }

  void valley() {
    plane(
      0,
      0,
      300,
      () => wash(0, 300, const [
        Color(0xff72adb1),
        Color(0xffbed1be),
        Color(0xffffe1b5),
        Color(0xffedac80),
      ]),
    );
    plane(22, 15, 200, () {
      const sun = Offset(320, 111);
      c.drawCircle(
        sun,
        80,
        Paint()
          ..shader = ui.Gradient.radial(sun, 80, const [
            Color(0xccfff1ad),
            Color(0x00fff1ad),
          ]),
      );
      c.drawCircle(sun, 29, p..color = const Color(0xfffff4c9));
      for (int i = 0; i < 38; i++) {
        c.drawOval(
          Rect.fromCenter(
            center: Offset(
              rng.nextDouble() * 500 - 50,
              48 + rng.nextDouble() * 125,
            ),
            width: 15 + rng.nextDouble() * 105,
            height: .5 + rng.nextDouble() * 1.8,
          ),
          p..color = const Color(0x4cfff9d9),
        );
      }
    });

    ridge(17, 0xffcb9c7b, [
      175,
      161,
      181,
      149,
      164,
      140,
      167,
      185,
      162,
      186,
      171,
      151,
      165,
      135,
      156,
      141,
    ], rough: 2);
    ridge(13, 0xff978b7b, [
      192,
      176,
      192,
      183,
      175,
      198,
      190,
      206,
      188,
      197,
      178,
      189,
      164,
      180,
      157,
    ]);
    ridge(10, 0xff637f79, [
      195,
      184,
      208,
      201,
      212,
      231,
      210,
      237,
      198,
      216,
      201,
      187,
      196,
    ]);
    ridge(7, 0xff375e60, [
      218,
      224,
      212,
      220,
      251,
      255,
      262,
      254,
      236,
      225,
      230,
      215,
      207,
    ], rough: 2);

    plane(
      0,
      236,
      500,
      () => wash(236, 510, const [
        Color(0xfff5cb94),
        Color(0xff97b2a3),
        Color(0xff396a6c),
        Color(0xff183b42),
      ]),
    );
    plane(5, 237, 402, () {
      for (int i = 0; i < 280; i++) {
        final x = rng.nextDouble() * 480 - 40;
        final y = 239 + rng.nextDouble() * 145;
        c.drawOval(
          Rect.fromLTWH(x, y, rng.nextDouble() * 22 + 1, 1.1),
          p..color = Color((x - 320).abs() < 25 ? 0x84fff5c7 : 0x35245058),
        );
      }
    });

    // The arches are open, so the river stays visible as the bridge moves.
    plane(2, 214, 286, () {
      const left = 246.0;
      const top = 229.0;
      final bridge = Path()
        ..moveTo(left, top)
        ..lineTo(left, 259);
      for (int i = 0; i < 7; i++) {
        final x = left + i * 28;
        bridge
          ..lineTo(x + 3, 259)
          ..lineTo(x + 3, 245)
          ..cubicTo(x + 3, 230, x + 25, 230, x + 25, 245)
          ..lineTo(x + 25, 259)
          ..lineTo(x + 28, 259);
      }
      bridge
        ..lineTo(442, top)
        ..close();
      c.drawPath(bridge, p..color = const Color(0xff805746));
      c.drawRect(
        const Rect.fromLTRB(246, 226, 442, 230),
        p..color = const Color(0xffc58a61),
      );
      c.drawRect(
        const Rect.fromLTRB(246, 225, 442, 227),
        p..color = const Color(0xffffd198),
      );
      for (int i = 0; i < 7; i++) {
        final x = left + i * 28;
        c.drawRect(
          Rect.fromLTWH(x, 242, 2, 17),
          p..color = const Color(0xffc68b60),
        );
        c.drawOval(
          Rect.fromLTWH(x - 7, 258, 15, 2),
          p..color = const Color(0x7059443c),
        );
        for (int row = 0; row < 8; row++) {
          final width = 3 + rng.nextDouble() * 9;
          final dx = rng.nextDouble() * 5 - 2.5;
          c.drawOval(
            Rect.fromCenter(
              center: Offset(x + dx, 261 + row * 2.4),
              width: width,
              height: 1.3,
            ),
            p..color = const Color(0x42674438),
          );
        }
      }
    });
    plane(-2, 154, 490, () {
      c.drawPath(
        Path()
          ..moveTo(-40, 198)
          ..quadraticBezierTo(66, 210, 109, 256)
          ..cubicTo(30, 264, 80, 280, 128, 300)
          ..quadraticBezierTo(166, 314, 172, 370)
          ..lineTo(-40, 474)
          ..close(),
        p..color = const Color(0xff426b60),
      );
      c.drawPath(
        Path()
          ..moveTo(49, 218)
          ..cubicTo(13, 232, 126, 241, 64, 253)
          ..cubicTo(30, 260, 28, 271, 70, 288)
          ..quadraticBezierTo(101, 301, 116, 335)
          ..lineTo(92, 336)
          ..cubicTo(82, 290, -36, 271, 61, 250)
          ..cubicTo(114, 240, 7, 233, 49, 218)
          ..close(),
        p..color = const Color(0xffdfa878),
      );
      for (final (x, y, w, h) in [
        (24.0, 203.0, 27.0, 18.0),
        (48.0, 193.0, 10.0, 29.0),
        (55.0, 211.0, 21.0, 15.0),
      ]) {
        c.drawRect(
          Rect.fromLTWH(x, y, w, h),
          p..color = const Color(0xffe6b37e),
        );
        c.drawRect(
          Rect.fromLTWH(x + w * .7, y, w * .3, h),
          p..color = const Color(0xff9d6951),
        );
        c.drawPath(
          Path()
            ..moveTo(x - 2, y)
            ..lineTo(x + w * .5, y - 6)
            ..lineTo(x + w + 2, y)
            ..close(),
          p..color = const Color(0xff8e5440),
        );
        c.drawRect(
          Rect.fromLTWH(x + 3, y + 4, 2.5, 5),
          p..color = const Color(0xff3b4c46),
        );
        if (w > 12) {
          c.drawRect(Rect.fromLTWH(x + w * .45, y + 4, 2.5, 5), p);
        }
      }
      for (final x in [12.0, 19.0, 28.0, 33.0, 71.0, 79.0, 85.0]) {
        c.drawOval(
          Rect.fromLTWH(x - 4, 203 + x * .22, 8, 17),
          p..color = const Color(0xff2a514a),
        );
      }
    });
    plane(-8, 159, 500, () {
      c.drawPath(
        Path()
          ..moveTo(-45, 292)
          ..quadraticBezierTo(110, 363, 220, 330)
          ..quadraticBezierTo(353, 348, 445, 244)
          ..lineTo(445, 501)
          ..lineTo(-45, 501)
          ..close(),
        p..color = const Color(0xff1f4a4b),
      );
      for (final (x, y, h) in [
        (6.0, 319.0, 100.0),
        (23.0, 324.0, 81.0),
        (45.0, 334.0, 62.0),
        (348.0, 344.0, 72.0),
        (376.0, 314.0, 104.0),
        (394.0, 308.0, 133.0),
        (412.0, 296.0, 71.0),
      ]) {
        final w = h * .078;
        c.drawRect(
          Rect.fromLTWH(x - 1.4, y - 28, 2.8, 39),
          p..color = const Color(0xff103e40),
        );
        c.drawPath(
          Path()
            ..moveTo(x, y - h)
            ..cubicTo(x - w, y - h * .8, x - 1.6 * w, y - h * .1, x, y)
            ..cubicTo(x + 1.5 * w, y - h * .1, x + w, y - h * .8, x, y - h)
            ..close(),
          p..color = const Color(0xff133e41),
        );
        for (int j = 0; j < 66; j++) {
          final t = rng.nextDouble();
          final radius =
              w * math.sin(t * math.pi) * (.5 + rng.nextDouble() * .4);
          c.drawCircle(
            Offset(x + (rng.nextBool() ? radius : -radius), y - t * h),
            1.5,
            p,
          );
        }
      }
      for (int i = 0; i < 165; i++) {
        final x = rng.nextDouble() * 470 - 35;
        final y = 360 - (x - 195).abs() * .23 + rng.nextDouble() * 16;
        c.drawOval(
          Rect.fromCenter(
            center: Offset(x, y),
            width: 8 + rng.nextDouble() * 18,
            height: 13 + rng.nextDouble() * 22,
          ),
          p..color = const Color(0xff153f42),
        );
      }
      c.drawRect(
        const Rect.fromLTRB(-40, 381, 440, 502),
        p..color = const Color(0xff0e323a),
      );
      c.drawRect(
        const Rect.fromLTRB(-40, 378, 440, 382),
        p..color = const Color(0xffbf8154),
      );
      c.drawRect(
        const Rect.fromLTRB(-40, 382, 440, 393),
        p..color = const Color(0xff854d38),
      );
    });
    plane(-11, 64, 127, () {
      for (final b in [
        const Offset(52, 97),
        const Offset(69, 83),
        const Offset(85, 102),
      ]) {
        c.drawPath(
          Path()
            ..moveTo(b.dx - 8, b.dy - 4)
            ..relativeQuadraticBezierTo(4, -1, 8, 4)
            ..relativeQuadraticBezierTo(3, -6, 9, -6)
            ..relativeQuadraticBezierTo(-6, 3, -9, 9)
            ..close(),
          p..color = const Color(0xff2b4851),
        );
      }
    });
  }
}

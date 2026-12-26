import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import 'album.dart';
import 'inpaint.dart';

class Layers {
  Layers(this.shader, this.images);
  final ui.FragmentShader shader;
  final List<ui.Image> images;
  double get aspect => images.first.width / images.first.height;

  bool get usesAi => images.length == 3;
  static Future<Layers> read(Photo photo, {bool ai = false}) async {
    final shader = (await ui.FragmentProgram.fromAsset(
      'shaders/parallax.frag',
    )).fragmentShader();
    final images = <ui.Image>[];
    try {
      final map = await portraitMapFile(photo);
      final back = ai && map != null ? await inpaintedBackground(photo) : null;
      for (final file in [photo.source, ?map, ?back]) {
        final codec = await ui.instantiateImageCodec(await file.readAsBytes());
        try {
          images.add((await codec.getNextFrame()).image);
        } finally {
          codec.dispose();
        }
      }
      for (int i = 0; i < 3; i++) {
        shader.setImageSampler(i, i < images.length ? images[i] : images.first);
      }
      return Layers(shader, images);
    } catch (_) {
      Layers(shader, images).dispose();
      rethrow;
    }
  }

  void dispose() {
    shader.dispose();
    for (final image in images) {
      image.dispose();
    }
  }
}

class PhotoPainter extends CustomPainter {
  PhotoPainter(this.layers, this.view) : super(repaint: view);
  final Layers layers;
  final ValueNotifier<Offset> view;
  @override
  void paint(Canvas canvas, Size size) {
    final shader = layers.shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, view.value.dx)
      ..setFloat(3, view.value.dy)
      ..setFloat(4, (layers.images.length - 1).toDouble());
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(PhotoPainter oldDelegate) =>
      oldDelegate.layers != layers || oldDelegate.view != view;
}

// Rasterize each depth band once per viewer. Limit texture height to the
// painted region and retain enough bleed for the full parallax travel.
class LakeCache {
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

// A built-in illustration with individually drawable planes, also available
// before the user grants any permissions.
class Lake extends CustomPainter {
  Lake([this.view, this.cache]) : super(repaint: view);
  final LakeCache? cache;
  final ValueNotifier<Offset>? view;
  @override
  bool shouldRepaint(Lake oldDelegate) =>
      oldDelegate.view != view || oldDelegate.cache != cache;
  @override
  void paint(Canvas canvas, Size size) {
    var c = canvas;
    final v = view?.value ?? Offset.zero;
    final scale = math.max(size.width / 400, size.height / 500);
    c.save();
    c.clipRect(Offset.zero & size);
    c.translate(
      (size.width - 400 * scale) / 2,
      (size.height - 500 * scale) / 2,
    );
    c.scale(scale);
    final bands = cache;
    if (bands != null && bands._bands.isNotEmpty) {
      bands._paint(canvas, v);
      canvas.restore();
      return;
    }
    final rng = math.Random(88);
    final p = Paint();
    void plane(double offset, double top, double bottom, void Function() draw) {
      if (bands != null) {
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
          bands._bands.add((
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
    bands?._paint(canvas, v);
    canvas.restore();
  }
}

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

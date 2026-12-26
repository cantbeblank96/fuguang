import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuguang/album.dart';
import 'package:fuguang/portrait.dart';
import 'package:fuguang/scene.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('去除孤立小块、半透明误检和针孔，保留第二个人', () {
    final raw = img.Image(width: 160, height: 120, numChannels: 1);
    for (final p in raw) {
      if ((p.x >= 20 && p.x <= 70 && p.y >= 20) ||
          (p.x >= 90 && p.x <= 114 && p.y >= 44) ||
          (p.x >= 125 && p.x < 128 && p.y >= 10 && p.y < 13)) {
        p.r = 255;
      }
      if (p.x > 122 && p.x < 150 && p.y > 60 && p.y < 79) p.r = 164;
    }
    raw.getPixel(46, 60).r = 0;
    final clean = cleanPortraitMask(raw);
    expect(clean[60 * 160 + 46], 255);
    expect(clean[64 * 160 + 100], 255);
    expect(clean[11 * 160 + 126], 0);
    expect(clean[64 * 160 + 140], 0);
    expect(clean[44 * 160 + 80], 0);
  });

  test('保边滤波把粗蒙版对齐到原图的高对比轮廓', () {
    final raw = img.Image(width: 60, height: 40, numChannels: 1);
    final source = img.Image(width: 240, height: 160);
    for (final p in raw) {
      if (p.x >= 20 && p.x < 40) p.r = 255;
    }
    for (final p in source) {
      p.r = p.x >= 82 && p.x < 158 ? 245 : 15;
    }
    final map = portraitMap(source, raw)!;
    expect(map.getPixel(81, 80).r, lessThan(100));
    expect(map.getPixel(82, 80).r, greaterThan(150));
    expect(map.getPixel(158, 80).r, lessThan(100));
    expect(map.getPixel(157, 80).r, greaterThan(150));
  });

  test('空蒙版回退到场景模式', () {
    final empty = img.Image(width: 80, height: 60, numChannels: 1);
    expect(portraitMap(img.Image(width: 100, height: 100), empty), isNull);
  });

  test('旧照片生成一次视差图，不修改源文件，实际着色器在正中和八个极限位置保持单一轮廓', () async {
    final dir = await Directory.systemTemp.createTemp('fuguang-map-');
    addTearDown(() => dir.delete(recursive: true));
    final photo = Photo(dir);
    final source = img.Image(width: 320, height: 180);
    final mask = img.Image(width: 128, height: 128, numChannels: 1);
    for (final p in source) {
      if (p.x >= 100 && p.x < 220 && p.y >= 36) {
        p.setRgb(245, 10, 10);
      } else {
        p.setRgb(12, 190, 210);
      }
    }
    for (final p in mask) {
      if (p.x >= 40 && p.x < 88 && p.y >= 26) p.r = 255;
    }
    final original = img.encodeJpg(source, quality: 97);
    final scores = img.encodePng(mask);
    await photo.source.writeAsBytes(original);
    await photo.mask.writeAsBytes(scores);
    final layers = await Layers.read(photo);
    addTearDown(layers.dispose);
    expect(layers.images.length, 2);
    final saved = await photo.motionMap.lastModified();
    expect(await portraitMapFile(photo), isNotNull);
    expect(await photo.motionMap.lastModified(), saved);
    expect(await photo.source.readAsBytes(), original);
    expect(await photo.mask.readAsBytes(), scores);
    // Cached AI photos must also open without loading the model a second time.
    final plate = img.Image(width: 320, height: 180);
    await photo.aiBackground.writeAsBytes(img.encodeJpg(plate));
    final cached = await Layers.read(photo, ai: true);
    addTearDown(cached.dispose);
    expect(cached.usesAi, isTrue);
    expect(layers.usesAi, isFalse);
    expect(await photo.motionMap.lastModified(), saved);
    final view = ValueNotifier(ui.Offset.zero);
    addTearDown(view.dispose);
    final painter = PhotoPainter(layers, view);
    for (int x = -1; x <= 1; x++) {
      for (int y = -1; y <= 1; y++) {
        view.value = ui.Offset(x.toDouble(), y.toDouble());
        final r = ui.PictureRecorder();
        painter.paint(ui.Canvas(r), const ui.Size(320, 180));
        final picture = r.endRecording();
        final frame = await picture.toImage(320, 180);
        picture.dispose();
        final rgba = (await frame.toByteData())!.buffer.asUint8List();
        frame.dispose();
        int edges = 0, left = -1, right = -1;
        bool inside = false;
        for (var col = 0; col < 320; col++) {
          final i = (90 * 320 + col) * 4;
          expect(rgba[i + 3], 255);
          final red = rgba[i] > 128;
          if (red != inside) {
            if (red) {
              left = col;
            } else {
              right = col;
            }
            inside = red;
            edges++;
          }
        }
        expect(edges, 2, reason: 'view $x,$y');
        if (x == 0 && y == 0) {
          expect(left, closeTo(100, 1));
          expect(right, closeTo(220, 1));
        } else {
          expect(right - left, inInclusiveRange(125, 129));
          if (x != 0) expect(((right + left) * .5 - 160) * x, lessThan(-1));
        }
      }
    }
  });
}

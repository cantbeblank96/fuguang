import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'desktop_vision.dart';
import 'portrait.dart';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_selfie_segmentation/google_mlkit_selfie_segmentation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

class Photo {
  Photo(this.dir);
  final Directory dir;
  File get source => File('${dir.path}/photo.jpg');
  File get aiBackground => File('${dir.path}/migan-v1.jpg');
  File get motionMap => File('${dir.path}/portrait-v2.png');
  File get mask => File('${dir.path}/mask.png');
  bool get portrait => mask.existsSync();
  DateTime get created => DateTime.fromMicrosecondsSinceEpoch(
    int.parse(dir.uri.pathSegments.reversed.elementAt(1)),
  );
}

Future<Directory> _root() async => Directory(
  '${(await getApplicationSupportDirectory()).path}/album',
).create(recursive: true);

Future<List<Photo>> loadPhotos() async {
  final entries = await (await _root()).list().toList();
  final photos = entries
      .whereType<Directory>()
      .where(
        (d) =>
            RegExp(r'^\d+$').hasMatch(d.uri.pathSegments.reversed.elementAt(1)),
      )
      .map(Photo.new)
      .where((p) => p.source.existsSync())
      .toList();
  return photos..sort((a, b) => b.created.compareTo(a.created));
}

// Decode once with the platform codec so EXIF rotation is baked into both layers.
Future<void> _normalize(File? file, File output, Uint8List? cameraBytes) async {
  final buffer = cameraBytes == null
      ? await ui.ImmutableBuffer.fromFilePath(file!.path)
      : await ui.ImmutableBuffer.fromUint8List(cameraBytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      final scale = math.min(1.0, 1600 / math.max(w, h));
      return ui.TargetImageSize(
        width: math.max(1, (w * scale).round()),
        height: math.max(1, (h * scale).round()),
      );
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final bytes = (await image.toByteData())!;
      await compute(_writeJpeg, (
        bytes.buffer,
        image.width,
        image.height,
        output.path,
      ));
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

void _writeJpeg((ByteBuffer, int, int, String) data) {
  final (buffer, w, h, path) = data;
  final pixels = img.Image.fromBytes(
    width: w,
    height: h,
    bytes: buffer,
    numChannels: 4,
  );
  File(path).writeAsBytesSync(img.encodeJpg(pixels, quality: 94));
}

Future<Photo> addPhoto(File? input, {Uint8List? cameraBytes}) async {
  final root = await _root();
  final id = DateTime.now().microsecondsSinceEpoch;
  final temp = Photo(await Directory('${root.path}/.$id').create());
  try {
    await _normalize(input, temp.source, cameraBytes);
    final model = Platform.isWindows
        ? null
        : SelfieSegmenter(mode: SegmenterMode.single, enableRawSizeMask: true);
    try {
      final mask = model == null
          ? await DesktopVision().segment(temp.source.path)
          : await model.processImage(InputImage.fromFilePath(temp.source.path));
      if (mask != null) {
        await compute(_split, (temp.dir.path, mask));
      }
    } on Exception catch (error) {
      debugPrint('人像分割不可用，已使用场景模式。$error');
    } finally {
      await model?.close();
    }
    return Photo(await temp.dir.rename('${root.path}/$id'));
  } catch (_) {
    if (await temp.dir.exists()) await temp.dir.delete(recursive: true);
    rethrow;
  }
}

void _split((String, SegmentationMask) data) {
  final (path, scores) = data;
  final n = scores.width * scores.height;
  if (n == 0 ||
      scores.confidences.length != n ||
      scores.confidences.where((v) => v > 0.8).length < n * 0.015 ||
      scores.confidences.where((v) => v < 0.1).length < n * 0.04) {
    return;
  }
  final photo = Photo(Directory(path));
  final mask = img.Image(
    width: scores.width,
    height: scores.height,
    numChannels: 1,
  );
  for (final p in mask) {
    final value = scores.confidences[p.y * mask.width + p.x];
    p.r = (value * 255).round().clamp(0, 255);
  }
  if (!_prepareMap(photo, mask)) return;
  photo.mask.writeAsBytesSync(img.encodePng(mask));
}

bool _prepareMap(Photo photo, img.Image raw) {
  final source = img.decodeJpg(photo.source.readAsBytesSync());
  if (source == null) return false;
  final map = portraitMap(source, raw);
  if (map == null) return false;
  final temp = File(
    '${photo.motionMap.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
  );
  try {
    temp.writeAsBytesSync(img.encodePng(map, level: 3));
    temp.renameSync(photo.motionMap.path);
  } finally {
    if (temp.existsSync()) temp.deleteSync();
  }
  return true;
}

bool _upgradeMap(String path) {
  final photo = Photo(Directory(path));
  final raw = img.decodePng(photo.mask.readAsBytesSync());
  return raw != null && _prepareMap(photo, raw);
}

// Legacy photos already contain the model scores. Reuse them locally and
// leave the original JPEG, scores and old background intact.
Future<File?> portraitMapFile(Photo photo) async {
  if (!photo.portrait) return null;
  try {
    if (photo.motionMap.existsSync() ||
        await compute(_upgradeMap, photo.dir.path)) {
      return photo.motionMap;
    }
  } on Exception catch (error) {
    debugPrint('无法更新人像图层，暂时使用场景景深。$error');
  }
  return null;
}

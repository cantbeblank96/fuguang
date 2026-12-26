import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:image/image.dart' as img;
import 'package:onnxruntime_v2/onnxruntime_v2.dart';

import 'album.dart';
import 'ort_bytes.dart';
import 'model_store.dart';

final modelDownload = ValueNotifier<int?>(null);
Future<void> _tail = Future.value();
final _jobs = <String, Future<File>>{};

// The cache belongs to the photo. Deleting the photo removes it too. Two
// viewers must not start two large CPU sessions for the same file.
Future<File> inpaintedBackground(Photo photo) {
  final key = photo.dir.path;
  if (photo.aiBackground.existsSync()) return Future.value(photo.aiBackground);
  return _jobs.putIfAbsent(key, () {
    // Serialize different photos too, so fast navigation cannot stack
    // inference sessions and their temporary buffers on memory-limited devices.
    final job = _tail.then((_) => _prepare(photo)).whenComplete(() {
      _jobs.remove(key);
    });
    _tail = job.then<void>((_) {}, onError: (Object _) {});
    return job;
  });
}

Future<File> _prepare(Photo photo) async {
  final result = photo.aiBackground;
  if (await result.exists()) return result;
  final map = await portraitMapFile(photo);
  if (map == null) throw StateError('No portrait mask');
  final home = await getApplicationSupportDirectory();
  final store = ModelStore(Directory('${home.path}/models'));
  late final Uint8List model;
  try {
    model = await store.load(
      progress: (v) => modelDownload.value = (v * 100).floor(),
    );
  } finally {
    modelDownload.value = null;
  }
  final jpg = await compute(_generate, (
    photo.source.path,
    map.path,
    model,
  ), debugLabel: 'MI-GAN');
  // The user may have deleted the photo while inference was running.
  final temp = File('${result.path}.tmp');
  try {
    await temp.writeAsBytes(jpg, flush: true);
    return await temp.rename(result.path);
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}

// MI-GAN pipeline v2 consumes uint8 NCHW RGB and a binary keep mask.
// The green channel measures distance from the subject. Clear a collar
// beyond the soft edge so the model cannot copy hair or shirt colors.
Uint8List keepMask(img.Image map) {
  final keep = Uint8List(map.width * map.height);
  var missing = 0;
  for (final p in map) {
    if (p.r > 15 || p.g < 14) {
      missing++;
    } else {
      keep[p.y * map.width + p.x] = 255;
    }
  }
  if (missing == 0 || missing >= keep.length * .98) {
    throw StateError('Invalid inpainting mask');
  }
  return keep;
}

Future<Uint8List> _generate((String, String, Uint8List) input) async {
  final (path, mapPath, model) = input;
  final source = img.decodeJpg(File(path).readAsBytesSync())!;
  final map = img.decodePng(File(mapPath).readAsBytesSync())!;
  final scale = math.min(1.0, 768 / math.max(map.width, map.height));
  final w = math.max(1, (map.width * scale).round());
  final h = math.max(1, (map.height * scale).round());
  final n = w * h;
  final photo = img.copyResize(
    source,
    width: w,
    height: h,
    interpolation: img.Interpolation.linear,
  );
  final mask = keepMask(
    img.copyResize(
      map,
      width: w,
      height: h,
      interpolation: img.Interpolation.linear,
    ),
  );
  final rgb = Uint8List(3 * n);
  for (final p in photo) {
    final i = p.y * w + p.x;
    rgb[i] = p.r.toInt();
    rgb[n + i] = p.g.toInt();
    rgb[2 * n + i] = p.b.toInt();
  }
  final channels = await _run(model, rgb, mask, w, h);
  final result = img.Image(width: w, height: h, numChannels: 3);
  final output = result.toUint8List();
  for (int i = 0; i < n; i++) {
    output[i * 3] = channels[i];
    output[i * 3 + 1] = channels[i + n];
    output[i * 3 + 2] = channels[i + 2 * n];
  }
  return img.encodeJpg(result, quality: 95);
}

Future<Uint8List> _run(
  Uint8List model,
  Uint8List rgb,
  Uint8List mask,
  int w,
  int h,
) async {
  OrtEnv.instance.init();
  OrtSessionOptions? options;
  OrtRunOptions? runOptions;
  OrtSession? session;
  OrtValueTensor? imageTensor, maskTensor;
  List<OrtValue?>? outputs;
  try {
    options = OrtSessionOptions()
      ..setIntraOpNumThreads(2)
      ..setInterOpNumThreads(1);
    // A single generation per session does not need a retained CPU arena.
    try {
      options.appendCPUProvider(CPUFlags.useNone);
    } on ArgumentError {
      // Some mobile builds only export the default provider.
    }
    session = OrtSession.fromBuffer(model, options);
    imageTensor = OrtValueTensor.createTensorWithDataList(rgb, [1, 3, h, w]);
    maskTensor = OrtValueTensor.createTensorWithDataList(mask, [1, 1, h, w]);
    runOptions = OrtRunOptions();
    outputs = session.run(runOptions, {
      'image': imageTensor,
      'mask': maskTensor,
    });
    return copyRgb(outputs.single!, 3 * w * h);
  } finally {
    if (outputs != null) {
      for (final item in outputs) {
        item?.release();
      }
    }
    imageTensor?.release();
    maskTensor?.release();
    runOptions?.release();
    await session?.release();
    options?.release();
    OrtEnv.instance.release();
  }
}

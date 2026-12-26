import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;

// The model is low resolution. Remove unsupported components there, before
// enlarging the mask, so thresholds do not depend on the camera resolution.
Uint8List cleanPortraitMask(img.Image raw) {
  final w = raw.width, h = raw.height;
  final labels = Uint8List(w * h);
  final confidence = Uint8List(w * h);
  for (final p in raw) {
    confidence[p.y * w + p.x] = p.r.toInt();
  }
  // A 3x3 majority filter suppresses single-pixel whiskers and pinholes.
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var votes = 0;
      for (var j = -1; j <= 1; j++) {
        final row = (y + j).clamp(0, h - 1) * w;
        for (var i = -1; i <= 1; i++) {
          if (confidence[row + (x + i).clamp(0, w - 1)] >= 142) votes++;
        }
      }
      if (votes >= 5) labels[y * w + x] = 255;
    }
  }

  final visited = Uint8List(labels.length);
  final queue = Int32List(labels.length);
  final cleaned = Uint8List.fromList(labels);
  for (var start = 0; start < labels.length; start++) {
    if (visited[start] != 0) continue;
    final label = labels[start];
    var end = 1, strong = 0;
    var touchesBorder = false;
    queue[0] = start;
    visited[start] = 1;
    for (var j = 0; j < end; j++) {
      final k = queue[j];
      final x = k % w, y = k ~/ w;
      if (x == 0 || y == 0 || x == w - 1 || y == h - 1) touchesBorder = true;
      if (confidence[k] >= 204) strong++;
      for (var yy = math.max(0, y - 1); yy <= math.min(h - 1, y + 1); yy++) {
        for (var xx = math.max(0, x - 1); xx <= math.min(w - 1, x + 1); xx++) {
          final n = yy * w + xx;
          if (visited[n] == 0 && labels[n] == label) {
            visited[n] = 1;
            queue[end++] = n;
          }
        }
      }
    }
    // Keep other real subjects, even if they are smaller than the main one.
    final speck =
        label == 255 && (end < labels.length * .001 || strong < end * .08);
    final pinhole = label == 0 && !touchesBorder && end < labels.length * .0005;
    if (speck || pinhole) {
      for (var i = 0; i < end; i++) {
        cleaned[queue[i]] = 255 - label;
      }
    }
  }
  return cleaned;
}

Uint8List _upsample(Uint8List mask, int mw, int mh, int w, int h) {
  final out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final sy = ((y + .5) * mh / h - .5).clamp(0.0, mh - 1.0);
    final a = sy.floor() * mw, b = math.min(mh - 1, sy.ceil()) * mw;
    final fy = sy - sy.floor();
    for (var x = 0; x < w; x++) {
      final sx = ((x + .5) * mw / w - .5).clamp(0.0, mw - 1.0);
      final l = sx.floor(), r = sx.ceil();
      final fx = sx - l;
      final top = mask[a + l] * (1 - fx) + mask[a + r] * fx;
      final bottom = mask[b + l] * (1 - fx) + mask[b + r] * fx;
      out[y * w + x] = (top + (bottom - top) * fy).round();
    }
  }
  return out;
}

// Joint bilateral refinement. Only neighborhoods crossing a boundary need
// color comparisons. The original image guides alignment of the silhouette.
Uint8List _refine(img.Image guide, img.Image raw, Uint8List clean) {
  final w = guide.width, h = guide.height;
  final base = _upsample(clean, raw.width, raw.height, w, h);
  final out = Uint8List.fromList(base);
  final rgb = guide.getBytes(order: img.ChannelOrder.rgb);
  final dx = math.max(1, (w / raw.width * .62).round());
  final dy = math.max(1, (h / raw.height * .62).round());
  final taps = <(int, int, double)>[
    for (int j = -4; j <= 4; j++)
      for (int i = -4; i <= 4; i++)
        (i * dx, j * dy, math.exp(-(i * i + j * j) / 12)),
  ];
  for (var y = 0; y < h; y++) {
    final above = math.max(0, y - dy * 4) * w;
    final below = math.min(h - 1, y + dy * 4) * w;
    for (var x = 0; x < w; x++) {
      final k = y * w + x;
      final label = base[k];
      final left = math.max(0, x - dx * 4), right = math.min(w - 1, x + dx * 4);
      if ((label == 0 || label == 255) &&
          base[above + x] == label &&
          base[below + x] == label &&
          base[y * w + left] == label &&
          base[y * w + right] == label &&
          base[above + left] == label &&
          base[above + right] == label &&
          base[below + left] == label &&
          base[below + right] == label) {
        continue;
      }
      final r = rgb[k * 3], g = rgb[k * 3 + 1], b = rgb[k * 3 + 2];
      double total = 0, score = 0;
      for (final (i, j, spatial) in taps) {
        final n = (y + j).clamp(0, h - 1) * w + (x + i).clamp(0, w - 1);
        final dr = rgb[n * 3] - r,
            dg = rgb[n * 3 + 1] - g,
            db = rgb[n * 3 + 2] - b;
        final color = 1 + (dr * dr + dg * dg + db * db) / 1800;
        final weight = spatial / (color * color);
        total += weight;
        score += base[n] * weight;
      }
      final t = ((score / (total * 255) - .34) / .44).clamp(0.0, 1.0);
      out[k] = (255 * t * t * (3 - 2 * t)).round();
    }
  }
  return out;
}

// 3-4 chamfer distance to the nearest person in actual photo proportions.
// Orthogonal steps cost 3, diagonal steps cost 4. Both passes are linear.
Uint16List _distance(Uint8List alpha, int w, int h) {
  final d = Uint16List(w * h);
  for (var i = 0; i < d.length; i++) {
    if (alpha[i] >= 128) continue;
    final x = i % w;
    var best = 30000;
    if (x > 0) best = math.min(best, d[i - 1] + 3);
    if (i >= w) {
      best = math.min(best, d[i - w] + 3);
      if (x > 0) best = math.min(best, d[i - w - 1] + 4);
      if (x + 1 < w) best = math.min(best, d[i - w + 1] + 4);
    }
    d[i] = best;
  }
  for (var i = d.length - 1; i >= 0; i--) {
    final x = i % w;
    var best = d[i];
    if (x + 1 < w) best = math.min(best, d[i + 1] + 3);
    if (i + w < d.length) {
      best = math.min(best, d[i + w] + 3);
      if (x > 0) best = math.min(best, d[i + w - 1] + 4);
      if (x + 1 < w) best = math.min(best, d[i + w + 1] + 4);
    }
    d[i] = best;
  }
  return d;
}

// R = soft portrait mask. G = conservative distance to the silhouette,
// saturated at 1/8 of the longer side. Keep RGB opaque for GPU sampling.
img.Image? portraitMap(img.Image source, img.Image raw) {
  final clean = cleanPortraitMask(raw);
  final count = clean.where((v) => v == 255).length;
  if (count < clean.length * .01 || count > clean.length * .97) return null;
  final long = math.max(source.width, source.height);
  final guide = long <= 960
      ? source
      : img.copyResize(
          source,
          width: math.max(1, (source.width * 960 / long).round()),
          height: math.max(1, (source.height * 960 / long).round()),
          interpolation: img.Interpolation.linear,
        );
  final w = guide.width, h = guide.height;
  final alpha = _refine(guide, raw, clean);
  final distance = _distance(alpha, w, h);
  final result = img.Image(width: w, height: h, numChannels: 3);
  final bytes = result.toUint8List();
  final scale = 255 * 8 / math.max(w, h);
  for (int i = 0; i < alpha.length; i++) {
    bytes[3 * i] = alpha[i];
    // sqrt(10) bounds 3-4 chamfer overestimation. Leave two texels for
    // bilinear interpolation and the soft fringe around the subject.
    bytes[3 * i + 1] = ((distance[i] / math.sqrt(10) - 2) * scale)
        .floor()
        .clamp(0, 255);
  }
  return result;
}

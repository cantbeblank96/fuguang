import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:ui' as ui;
import 'desktop_vision.dart';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'settings.dart';

enum Tracking {
  off,
  starting,
  searching,
  calibrating,
  following,
  eyesClosed,
  unavailable,
}

// Coordinates are normalized in the upright, mirrored camera view.
class MonitorFrame {
  const MonitorFrame({
    this.face,
    this.left,
    this.right,
    this.mid,
    this.origin,
    this.image,
  });
  final Rect? face;
  final Offset? left, right, mid, origin;
  final ui.Image? image;
}

class Viewpoint {
  Offset? _origin;
  Offset? get origin => _origin;
  Offset position = Offset.zero;
  double zoom = 1;
  double? _baseline;
  int _misses = 0;
  final _clock = Stopwatch()..start();
  Offset? _anchor;
  Offset _sum = Offset.zero;
  int _firstMs = 0, _samples = 0;
  double _spanSum = 0;
  int _lastMs = -1;

  void center() {
    _misses = 0;
    _origin = null;
    _baseline = null;
    _anchor = null;
    position = Offset.zero;
    zoom = 1;
  }

  // Both coordinates are normalized independently. Measure in units of
  // frame width, otherwise tilting the head would change apparent distance.
  static double eyeSpan(Offset a, Offset b, double heightOverWidth) {
    final d = a - b;
    return Offset(d.dx, d.dy * heightOverWidth).distance;
  }

  Tracking sample(
    Offset? eyes, {
    bool closed = false,
    double? span,
    int? timeMs,
  }) {
    final now = timeMs ?? _clock.elapsedMilliseconds;
    if (eyes == null ||
        !eyes.isFinite ||
        eyes.dx < 0 ||
        eyes.dx > 1 ||
        eyes.dy < 0 ||
        eyes.dy > 1) {
      _anchor = null;
      if (++_misses >= 6 || (_lastMs >= 0 && now - _lastMs >= 300)) center();
      return Tracking.searching;
    }
    if (_lastMs >= 0 && now - _lastMs >= 450) center();
    _lastMs = now;
    _misses = 0;
    if (closed) {
      _anchor = null;
      return Tracking.eyesClosed;
    }
    final hasSpan = span != null && span.isFinite && span > .018 && span < .65;
    if (_origin == null) {
      // Don't latch onto a half-visible face as it crosses the boundary.
      if (!hasSpan ||
          eyes.dx < .24 ||
          eyes.dx > .76 ||
          eyes.dy < .16 ||
          eyes.dy > .80) {
        _anchor = null;
        return Tracking.calibrating;
      }
      if (_anchor == null ||
          (eyes - _anchor!).distance > .022 ||
          (span / (_spanSum / _samples) - 1).abs() > .075) {
        _anchor = eyes;
        _firstMs = now;
        _sum = Offset.zero;
        _samples = 0;
        _spanSum = 0;
      }
      _sum += eyes;
      _spanSum += span;
      _samples++;
      if (_samples < 4 || now - _firstMs < 180) return Tracking.calibrating;
      _origin = _sum / _samples.toDouble();
      _baseline = _spanSum / _samples;
      _anchor = null;
      return Tracking.following;
    }

    final settings = FollowSettings.current;
    final delta = (eyes - _origin!) * settings.sensitivity;
    position = Offset(delta.dx.clamp(-1, 1), delta.dy.clamp(-1, 1));
    if (hasSpan) {
      final change = math.log(span / _baseline!);
      final movement = change.sign * math.max(0.0, change.abs() - .03);
      zoom = (1 + movement * settings.zoom / 125).clamp(.88, 1.24);
    }
    return Tracking.following;
  }
}

// Allow for jitter in camera callbacks without accumulating debt after stalls.
class FrameGate {
  int _due = 0;
  void reset() => _due = 0;
  bool accept(int micros, int hz) {
    final period = (1000000 / hz).round();
    if (micros + period ~/ 8 < _due) return false;
    _due = (_due < micros - period ? micros : _due) + period;
    return true;
  }
}

class Tracker extends ValueNotifier<Tracking> {
  Tracker(this.move) : super(Tracking.off);
  final ValueChanged<Offset> move;
  final view = Viewpoint();
  final monitor = ValueNotifier<MonitorFrame?>(null);
  CameraController? get camera => _camera;
  bool _show = false;
  bool _decoding = false;
  int _previewEpoch = 0;

  void applySettings() {
    _desktop?.applySettings();
    _gate.reset();
  }

  void showMonitor(bool visible) {
    if (_show == visible) return;
    _show = visible;
    _desktop?.setMonitor(visible);
    _clearFrame();
  }

  void _clearFrame() {
    _previewEpoch++;
    final old = monitor.value?.image;
    monitor.value = null;
    old?.dispose();
  }

  void _desktopFrame(String line) {
    final data = jsonDecode(line) as Map<String, dynamic>;
    final eyes = data['eyes'] as List?;
    final left = eyes == null ? null : Offset(eyes[0], eyes[1]);
    final right = eyes == null ? null : Offset(eyes[2], eyes[3]);
    final mid = left == null || right == null ? null : (left + right) / 2;
    if (data['preview'] != true) {
      value = view.sample(
        mid,
        closed: data['closed'] == true,
        span: left == null || right == null
            ? null
            : Viewpoint.eyeSpan(
                left,
                right,
                (data['ratio'] as num?)?.toDouble() ?? .75,
              ),
      );
      move(view.position);
      return;
    }
    if (!_show || _decoding || data['image'] == null) return;
    final b = data['box'] as List?;
    final box = b == null ? null : Rect.fromLTRB(b[0], b[1], b[2], b[3]);
    unawaited(
      _decode(
        data['image'],
        MonitorFrame(
          face: box,
          left: left,
          right: right,
          mid: mid,
          origin: view._origin,
        ),
      ),
    );
  }

  // Drop late preview frames instead of blocking the parallax motion.
  Future<void> _decode(String jpeg, MonitorFrame frame) async {
    _decoding = true;
    final epoch = _previewEpoch;
    try {
      final codec = await ui.instantiateImageCodec(base64Decode(jpeg));
      try {
        final image = (await codec.getNextFrame()).image;
        if (epoch != _previewEpoch) {
          image.dispose();
          return;
        }
        final previous = monitor.value?.image;
        monitor.value = MonitorFrame(
          image: image,
          face: frame.face,
          left: frame.left,
          right: frame.right,
          mid: frame.mid,
          origin: frame.origin,
        );
        previous?.dispose();
      } finally {
        codec.dispose();
      }
    } on Exception {
      // A corrupt preview must not interrupt face detection.
    } finally {
      _decoding = false;
    }
  }

  final _clock = Stopwatch()..start();
  final _gate = FrameGate();
  (CameraImage, int)? _pending;
  int _errors = 0;
  bool frameFailed = false;
  DesktopVision? _desktop;
  CameraController? _camera;
  FaceDetector? _detector;
  Future<void> _queue = Future.value();
  Future<void>? _processing;
  int _generation = 0;
  bool get active => value != Tracking.off && value != Tracking.unavailable;

  void center() {
    _clearFrame();
    view.center();
    move(Offset.zero);
  }

  void switchOn(bool enabled) {
    final token = ++_generation;
    if (enabled) {
      _errors = 0;
      frameFailed = false;
    }
    center();
    value = enabled ? Tracking.starting : Tracking.off;
    _queue = _queue.then((_) async {
      await _release();
      if (!enabled || token != _generation) return;
      try {
        if (Platform.isWindows) {
          final desktop = _desktop = DesktopVision()..setMonitor(_show);
          unawaited(
            desktop.stream(
              preview: false,
              onFrame: (line) {
                if (token != _generation) return;
                _desktopFrame(line);
              },
              onError: () {
                if (token == _generation) _fail();
              },
            ),
          );
          return;
        }
        final front = (await availableCameras()).firstWhere(
          (c) => c.lensDirection == CameraLensDirection.front,
        );
        if (token != _generation) return;
        final camera = _camera = CameraController(
          front,
          ResolutionPreset.medium,
          enableAudio: false,
          imageFormatGroup: Platform.isAndroid
              ? ImageFormatGroup.nv21
              : ImageFormatGroup.bgra8888,
        );
        await camera.initialize();
        if (token != _generation) return;
        _detector = FaceDetector(
          options: FaceDetectorOptions(
            enableClassification: true,
            enableLandmarks: true,
          ),
        );
        _errors = 0;
        value = Tracking.searching;
        await camera.startImageStream((frame) {
          if (token != _generation) return;
          final now = _clock.elapsedMicroseconds;
          if (_processing != null) {
            _pending = (frame, now);
            return;
          }
          _submit(frame, front, token, now);
        });
      } catch (e) {
        if (token == _generation) _fail();
      }
    });
  }

  void _submit(
    CameraImage frame,
    CameraDescription front,
    int token,
    int captured,
  ) {
    final now = _clock.elapsedMicroseconds;
    if (now - captured > 50000 ||
        !_gate.accept(now, FollowSettings.current.hz)) {
      return;
    }
    _processing = _detect(frame, front, token).whenComplete(() {
      _processing = null;
      final pending = _pending;
      _pending = null;
      if (token == _generation && pending != null) {
        _submit(pending.$1, front, token, pending.$2);
      }
    });
  }

  void _fail() {
    switchOn(false);
    value = Tracking.unavailable;
  }

  Future<void> _detect(
    CameraImage image,
    CameraDescription front,
    int token,
  ) async {
    try {
      // Portrait capture. AVFoundation already rotates and mirrors front frames.
      final rotate = Platform.isAndroid ? front.sensorOrientation : 0;
      final swap = rotate == 90 || rotate == 270;
      final plane = image.planes.single;
      final input = InputImage.fromBytes(
        bytes: plane.bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: InputImageRotationValue.fromRawValue(rotate)!,
          format: Platform.isAndroid
              ? InputImageFormat.nv21
              : InputImageFormat.bgra8888,
          bytesPerRow: plane.bytesPerRow,
        ),
      );
      final faces = await _detector!.processImage(input);
      if (token != _generation) return;
      Offset? eyes, leftPoint, rightPoint;
      Rect? faceBox;
      Offset normalize(double x, double y) {
        final u = x / (swap ? image.height : image.width);
        return Offset(
          Platform.isAndroid ? 1 - u : u,
          y / (swap ? image.width : image.height),
        );
      }

      bool closed = false;
      if (faces.isNotEmpty) {
        final face = faces.reduce(
          (a, b) => a.boundingBox.width > b.boundingBox.width ? a : b,
        );
        final left = face.landmarks[FaceLandmarkType.leftEye]?.position;
        final right = face.landmarks[FaceLandmarkType.rightEye]?.position;
        final box = face.boundingBox;
        final mid = left != null && right != null
            ? Offset((left.x + right.x) / 2, (left.y + right.y) / 2)
            : Offset(box.center.dx, box.top + box.height * .4);
        eyes = normalize(mid.dx, mid.dy);
        if (left != null && right != null) {
          leftPoint = normalize(left.x.toDouble(), left.y.toDouble());
          rightPoint = normalize(right.x.toDouble(), right.y.toDouble());
        }
        faceBox = Rect.fromPoints(
          normalize(box.left, box.top),
          normalize(box.right, box.bottom),
        );
        closed =
            (face.leftEyeOpenProbability ?? 1) < .32 &&
            (face.rightEyeOpenProbability ?? 1) < .32;
      }
      value = view.sample(
        eyes,
        closed: closed,
        span: leftPoint == null || rightPoint == null
            ? null
            : Viewpoint.eyeSpan(
                leftPoint,
                rightPoint,
                swap ? image.width / image.height : image.height / image.width,
              ),
      );
      move(view.position);
      if (_show) {
        monitor.value = MonitorFrame(
          face: faceBox,
          left: leftPoint,
          right: rightPoint,
          mid: eyes,
          origin: view._origin,
        );
      }
      _errors = 0;
    } catch (_) {
      if (token == _generation && ++_errors >= 4) {
        frameFailed = true;
        _fail();
      }
    }
  }

  Future<void> _release() async {
    _pending = null;
    _gate.reset();
    _desktop?.stop();
    _desktop = null;
    final cam = _camera;
    _camera = null;
    try {
      if (cam != null && cam.value.isStreamingImages) {
        await cam.stopImageStream();
      }
    } catch (_) {}
    await _processing;
    try {
      await cam?.dispose();
    } catch (_) {}
    try {
      await _detector?.close();
    } catch (_) {}
    _detector = null;
  }

  @override
  void dispose() {
    ++_generation;
    ++_previewEpoch;
    monitor.value?.image?.dispose();
    monitor.dispose();
    _queue = _queue.then((_) => _release());
    super.dispose();
  }
}

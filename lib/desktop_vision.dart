import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:google_mlkit_selfie_segmentation/google_mlkit_selfie_segmentation.dart';
import 'package:material_ui/material_ui.dart';
import 'settings.dart';

class DesktopVision {
  DesktopVision({String? directory})
    : directory =
          directory ??
          '${File(Platform.resolvedExecutable).parent.path}/vision';
  final String directory;
  Process? _worker;
  bool _stopped = false;
  bool _monitor = false;

  void applySettings() {
    final config = FollowSettings.current;
    if (!_stopped) {
      _worker?.stdin.writeln('rate ${config.hz} ${config.preview}');
    }
  }

  void setMonitor(bool visible) {
    _monitor = visible;
    if (!_stopped) _worker?.stdin.writeln(visible ? 'show' : 'hide');
  }

  Future<Process> _start(List<String> arguments) async {
    final process = await Process.start(
      '$directory/python.exe',
      ['-B', '-u', 'vision.py', ...arguments],
      workingDirectory: directory,
      environment: {'MPLBACKEND': 'Agg', 'OPENBLAS_NUM_THREADS': '1'},
    );
    process.stderr.drain<void>();
    if (_stopped) {
      process.kill();
      throw StateError('Camera closed');
    }
    _worker = process;
    if (arguments.first == 'track') {
      unawaited(process.stdin.done.catchError((Object _) {}));
      applySettings();
      if (_monitor) setMonitor(true);
    }
    return process;
  }

  Future<SegmentationMask> segment(String path) async {
    final process = await _start(['mask', File(path).absolute.path]);
    try {
      final bytes = await process.stdout
          .expand((chunk) => chunk)
          .toList()
          .timeout(const Duration(seconds: 100));
      if (await process.exitCode != 0 || bytes.length != 256 * 256) {
        throw const FormatException('Missing segmentation mask');
      }
      return SegmentationMask(
        width: 256,
        height: 256,
        confidences: bytes.map((v) => v / 255).toList(growable: false),
      );
    } finally {
      stop();
    }
  }

  Future<void> stream({
    required bool preview,
    required ValueChanged<String> onFrame,
    required VoidCallback onError,
  }) async {
    try {
      final process = await _start([preview ? 'preview' : 'track']);
      final lines = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(const Duration(seconds: 90));
      await for (final line in lines) {
        if (_stopped) return;
        onFrame(line);
      }
    } catch (_) {
      // Unexpected EOF and camera initialization errors share the same UI.
    } finally {
      if (!_stopped) {
        stop();
        onError();
      }
    }
  }

  void stop() {
    _stopped = true;
    _worker?.kill();
    _worker = null;
  }
}

class DesktopCapture extends StatefulWidget {
  const DesktopCapture({super.key});
  @override
  State<DesktopCapture> createState() => _DesktopCaptureState();
}

class _DesktopCaptureState extends State<DesktopCapture> {
  final worker = DesktopVision();
  Uint8List? frame;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    worker.stream(
      preview: true,
      onFrame: (line) {
        final bytes = base64Decode(line);
        if (mounted) setState(() => frame = bytes);
      },
      onError: () {
        if (mounted) setState(() => failed = true);
      },
    );
  }

  @override
  void dispose() {
    worker.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('拍照'),
    content: SizedBox(
      width: 640,
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: failed
            ? const Center(child: Text('摄像头不可用，请检查系统权限或关闭其他使用相机的应用。'))
            : frame == null
            ? const Center(child: CircularProgressIndicator())
            : Image.memory(frame!, gaplessPlayback: true),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton.icon(
        onPressed: failed || frame == null
            ? null
            : () {
                worker.stop();
                Navigator.pop(context, frame);
              },
        icon: const Icon(Icons.camera_alt_outlined),
        label: const Text('拍摄并导入'),
      ),
    ],
  );
}

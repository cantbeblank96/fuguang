import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'settings.dart';
import 'album.dart';
import 'inpaint.dart';
import 'scene.dart';
import 'illustrations.dart';
import 'monitor.dart';
import 'tracker.dart';

class Viewer extends StatefulWidget {
  const Viewer({super.key, this.photo, this.sample = AlbumSample.lake});
  final Photo? photo;
  final AlbumSample sample;
  @override
  State<Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<Viewer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final view = ValueNotifier(Offset.zero);
  final zoom = ValueNotifier(1.0);
  int _generation = 0;
  bool _generating = false;
  bool _aiFailed = false;
  double get _targetScale => tracker.active && FollowSettings.current.zoom != 0
      ? 1 + (tracker.view.zoom - 1) * strength
      : 1;
  final _landscape = LandscapeCache();
  Duration? _previous;
  late final Tracker tracker;
  late final Ticker ticker;
  Offset target = Offset.zero;
  double strength = .8;
  bool failed = false;
  Layers? layers;
  MonitorMode mode = MonitorMode.hidden;

  void _switchMode(MonitorMode next) {
    tracker.showMonitor(next != MonitorMode.hidden);
    setState(() => mode = next);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    tracker = Tracker(_move);
    ticker = createTicker((elapsed) {
      final end = target * strength;
      final dt = _previous == null
          ? 16667
          : (elapsed - _previous!).inMicroseconds;
      _previous = elapsed;
      final alpha = FollowSettings.current.blend(
        (end - view.value).distance,
        dt,
      );
      final next = Offset.lerp(view.value, end, alpha)!;
      final targetScale = _targetScale;
      final scale =
          zoom.value +
          (targetScale - zoom.value) *
              (1 - math.pow(.78, dt.clamp(1000, 66667) * 60 / 1e6));
      final settled = (targetScale - scale).abs() < .0006;
      zoom.value = settled ? targetScale : scale;
      final still = (next - end).distance < .001;
      view.value = still ? end : next;
      if (still && settled) ticker.stop();
    });
    if (widget.photo != null) _load(widget.photo!);
  }

  Future<void> _load(Photo photo) async {
    final ticket = ++_generation;
    final ai = photo.portrait && FollowSettings.current.ai;
    bool current() => mounted && ticket == _generation;
    Future<void> swap(bool useAi) async {
      final result = await Layers.read(photo, ai: useAi);
      if (!current()) {
        result.dispose();
        return;
      }
      final previous = layers;
      setState(() => layers = result);
      if (previous != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          previous.dispose();
        });
      }
    }

    setState(() {
      _generating = ai;
      _aiFailed = false;
      failed = false;
    });
    try {
      // Keep the interactive lightweight image on screen during generation.
      if (!ai) {
        if (layers == null || layers!.usesAi) await swap(false);
        return;
      }
      if (layers == null && !photo.aiBackground.existsSync()) await swap(false);
      if (!current() || layers?.usesAi == true) return;
      try {
        await swap(true);
        if (current() && !layers!.usesAi) setState(() => _aiFailed = true);
      } catch (error) {
        debugPrint('AI 补全不可用，保留轻量视差。$error');
        if (current() && layers == null) await swap(false);
        if (current()) setState(() => _aiFailed = true);
      }
    } catch (e) {
      if (current()) setState(() => failed = layers == null);
    } finally {
      if (current()) setState(() => _generating = false);
    }
  }

  void _move(Offset point) {
    target = point;
    if (!ticker.isActive &&
        (view.value != point * strength || zoom.value != _targetScale)) {
      _previous = null;
      ticker.start();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      tracker.switchOn(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    tracker.dispose();
    ticker.dispose();
    view.dispose();
    zoom.dispose();
    layers?.dispose();
    _landscape.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    tracker.switchOn(false);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这张照片？'),
        content: const Text('将移除浮光中的照片和图层，系统相册不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (yes == true && mounted) Navigator.pop(context, true);
  }

  Widget _surface() {
    if (failed) {
      return const Text('无法显示这张照片', style: TextStyle(color: Colors.white));
    }
    if (widget.photo != null && layers == null) {
      return const CircularProgressIndicator(color: Colors.white);
    }
    return AspectRatio(
      aspectRatio: layers?.aspect ?? .8,
      child: LayoutBuilder(
        builder: (context, box) {
          void drag(Offset pos) {
            final half = box.biggest.center(Offset.zero);
            _move(
              Offset(
                ((pos.dx - half.dx) / half.dx).clamp(-1, 1),
                ((pos.dy - half.dy) / half.dy).clamp(-1, 1),
              ),
            );
          }

          return MouseRegion(
            onHover: (event) {
              if (!tracker.active) drag(event.localPosition);
            },
            onExit: (_) {
              if (!tracker.active) _move(Offset.zero);
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (details) {
                if (tracker.active) tracker.switchOn(false);
                drag(details.localPosition);
              },
              onPanUpdate: (details) => drag(details.localPosition),
              onPanEnd: (_) => _move(Offset.zero),
              onPanCancel: () => _move(Offset.zero),
              child: ClipRect(
                child: ValueListenableBuilder<double>(
                  valueListenable: zoom,
                  builder: (context, scale, child) =>
                      Transform.scale(scale: scale, child: child),
                  child: RepaintBoundary(
                    child: layers == null
                        ? SampleArt(
                            widget.sample,
                            view: view,
                            cache: _landscape,
                          )
                        : CustomPaint(painter: PhotoPainter(layers!, view)),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final photo = widget.photo;
    return Scaffold(
      backgroundColor: const Color(0xff0e191b),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        centerTitle: true,
        title: Text(
          photo == null
              ? widget.sample.title
              : photo.portrait
              ? '人像分层'
              : '场景景深',
          style: const TextStyle(fontSize: 17, letterSpacing: 1.5),
        ),
        actions: [
          IconButton(
            tooltip: '高级设置',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () async {
              final old = FollowSettings.current.ai;
              if (await advancedSettings(context) && mounted) {
                tracker.applySettings();
                setState(() {});
                _move(target);
                if (photo != null &&
                    (old != FollowSettings.current.ai || _aiFailed)) {
                  unawaited(_load(photo));
                }
              }
            },
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: mode == MonitorMode.hidden
                  ? Colors.white
                  : const Color(0xff9ceace),
            ),
            onPressed: () => _switchMode(
              mode != MonitorMode.hidden
                  ? MonitorMode.hidden
                  : MediaQuery.sizeOf(context).width >= 640
                  ? MonitorMode.beside
                  : MonitorMode.floating,
            ),
            icon: Icon(
              mode == MonitorMode.hidden
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              size: 19,
            ),
            label: Text(mode == MonitorMode.hidden ? '观察窗' : '收起'),
          ),
          if (photo != null)
            IconButton(
              tooltip: '删除',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: MonitorLayout(
                tracker: tracker,
                view: view,
                mode: mode,
                change: _switchMode,
                photo: _surface(),
              ),
            ),
            ValueListenableBuilder(
              valueListenable: tracker,
              builder: (context, state, _) {
                final hint = switch (state) {
                  Tracking.off =>
                    Platform.isWindows
                        ? '在画面上移动鼠标，或开启摄像头跟随'
                        : '拖动画面，或开启前置摄像头跟随',
                  Tracking.starting => '正在开启摄像头…',
                  Tracking.searching => '请正对摄像头，保持脸部在画面中',
                  Tracking.calibrating => '请将双眼移到画面中间，停稳片刻自动校准',
                  Tracking.following =>
                    FollowSettings.current.zoom > 0
                        ? '已跟随 · 左右移动看视差，靠近或后退调远近'
                        : '已跟随 · 左右移动看视差，拖动切回手动',
                  Tracking.eyesClosed => '双眼闭合，暂停跟随',
                  Tracking.unavailable =>
                    tracker.frameFailed
                        ? '人脸检测失败，请重试或拖动画面'
                        : '跟随不可用，请检查相机权限或拖动画面',
                };
                return ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
                    child: Column(
                      children: [
                        if (photo != null && photo.portrait)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (_generating)
                                  const Padding(
                                    padding: EdgeInsets.only(right: 8),
                                    child: SizedBox.square(
                                      dimension: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.5,
                                        color: Color(0xffa4e0cb),
                                      ),
                                    ),
                                  ),
                                Flexible(
                                  child: _aiFailed
                                      ? TextButton(
                                          onPressed: () =>
                                              unawaited(_load(photo)),
                                          child: const Text(
                                            'AI 不可用，已使用轻量视差 · 重试',
                                            style: TextStyle(
                                              color: Color(0xffa4e0cb),
                                              fontSize: 12,
                                            ),
                                          ),
                                        )
                                      : ValueListenableBuilder<int?>(
                                          valueListenable: modelDownload,
                                          builder: (context, pct, child) => Text(
                                            _generating
                                                ? (pct == null
                                                      ? '正在本机补全背景，可继续预览'
                                                      : pct == 100
                                                      ? '正在校验模型…'
                                                      : '正在下载 AI 模型 $pct% · 约 28 MB')
                                                : layers?.usesAi == true
                                                ? 'AI 背景补全'
                                                : '轻量视差',
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xffa4e0cb),
                                            ),
                                          ),
                                        ),
                                ),
                              ],
                            ),
                          ),
                        Text(
                          hint,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xffc0ceca),
                            fontSize: 13,
                          ),
                        ),
                        Row(
                          children: [
                            if (tracker.active &&
                                FollowSettings.current.zoom != 0)
                              ValueListenableBuilder<double>(
                                valueListenable: zoom,
                                builder: (context, v, _) => SizedBox(
                                  width: 84,
                                  child: Text(
                                    '缩放 ${(v * 100).round()}%',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xffa4e0cb),
                                    ),
                                  ),
                                ),
                              ),
                            const Text(
                              '景深',
                              style: TextStyle(color: Colors.white),
                            ),
                            Expanded(
                              child: Slider(
                                value: strength,
                                activeColor: const Color(0xffa4e0cb),
                                inactiveColor: Colors.white24,
                                onChanged: (s) {
                                  setState(() => strength = s);
                                  _move(target);
                                },
                              ),
                            ),
                            Text(
                              '${(strength * 100).round()}%',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: math.min(
                                MediaQuery.sizeOf(context).width * .55,
                                235,
                              ),
                              height: 48,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xffb7ead5),
                                  foregroundColor: const Color(0xff10362f),
                                ),
                                onPressed: failed
                                    ? null
                                    : () => tracker.switchOn(!tracker.active),
                                icon: Icon(
                                  tracker.active
                                      ? Icons.pause_rounded
                                      : Icons.face_retouching_natural,
                                ),
                                label: Text(tracker.active ? '关闭跟随' : '开启跟随'),
                              ),
                            ),
                            const SizedBox(width: 14),
                            IconButton.outlined(
                              tooltip: '重新居中',
                              color: Colors.white,
                              icon: const Icon(
                                Icons.center_focus_strong_rounded,
                              ),
                              onPressed: tracker.center,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

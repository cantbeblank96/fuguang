import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'tracker.dart';

enum MonitorMode { hidden, beside, floating }

const _mint = Color(0xff9ceace);
const _gold = Color(0xffffcc81);

class MonitorLayout extends StatefulWidget {
  const MonitorLayout({
    super.key,
    required this.tracker,
    required this.view,
    required this.mode,
    required this.change,
    required this.photo,
  });
  final Tracker tracker;
  final ValueNotifier<Offset> view;
  final MonitorMode mode;
  final ValueChanged<MonitorMode> change;
  final Widget photo;

  @override
  State<MonitorLayout> createState() => _MonitorLayoutState();
}

class _MonitorLayoutState extends State<MonitorLayout> {
  Offset? position;

  @override
  Widget build(BuildContext context) {
    final photo = Center(child: widget.photo);
    if (widget.mode == MonitorMode.hidden) return photo;
    return LayoutBuilder(
      builder: (context, c) {
        final floating = widget.mode == MonitorMode.floating;
        final w = c.maxWidth, h = c.maxHeight;
        final width = floating
            ? math.min(w, (w * .4).clamp(158.0, 246.0))
            : math.min(322.0, w * .44);
        final compact = floating || width < 245 || h < 335;
        final height = math.min(
          h,
          width * (w < 600 ? 1.26 : .75) + (compact ? 40 : 158),
        );
        final panel = SizedBox(
          width: width,
          height: height,
          child: _MonitorCard(
            tracker: widget.tracker,
            view: widget.view,
            compact: compact,
            floating: floating,
            change: widget.change,
          ),
        );
        if (!floating) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(child: photo),
                  SizedBox(width: w < 600 ? 6 : 18),
                  panel,
                  SizedBox(width: w < 600 ? 6 : 18),
                ],
              ),
            ),
          );
        }
        // Clamp on every build so resizing the window cannot strand the controls.
        Offset clamp(Offset point) => Offset(
          point.dx.clamp(0.0, w - width),
          point.dy.clamp(0.0, h - height),
        );
        final topLeft = clamp(position ?? Offset(w - width - 12, 10));
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            photo,
            Positioned(
              left: topLeft.dx,
              top: topLeft.dy,
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: GestureDetector(
                  key: const ValueKey('monitor-drag'),
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => position = topLeft,
                  onPanUpdate: (d) => setState(
                    () => position = clamp((position ?? topLeft) + d.delta),
                  ),
                  child: panel,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MonitorCard extends StatelessWidget {
  const _MonitorCard({
    required this.tracker,
    required this.view,
    required this.compact,
    required this.floating,
    required this.change,
  });
  final Tracker tracker;
  final ValueNotifier<Offset> view;
  final bool compact, floating;
  final ValueChanged<MonitorMode> change;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xff192c30),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white24),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 14,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          final header = math.min(c.maxHeight, 42.0);
          return Column(
            children: [
              SizedBox(
                height: header,
                child: Row(
                  children: [
                    const SizedBox(width: 9),
                    if (c.maxWidth >= 198)
                      Icon(
                        floating
                            ? Icons.drag_indicator
                            : Icons.center_focus_strong,
                        color: _mint,
                        size: 18,
                      ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        compact ? '跟随' : '跟随观察窗',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: floating ? '并列显示' : '切换小窗',
                      color: Colors.white70,
                      iconSize: 18,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      onPressed: () => change(
                        floating ? MonitorMode.beside : MonitorMode.floating,
                      ),
                      icon: Icon(
                        floating
                            ? Icons.view_week_outlined
                            : Icons.picture_in_picture_alt_rounded,
                      ),
                    ),
                    IconButton(
                      tooltip: '收起观察窗',
                      color: Colors.white70,
                      iconSize: 18,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      onPressed: () => change(MonitorMode.hidden),
                      icon: const Icon(Icons.remove_rounded),
                    ),
                    const SizedBox(width: 3),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: ColoredBox(
                      color: const Color(0xff091415),
                      child: ValueListenableBuilder(
                        valueListenable: tracker,
                        builder: (context, state, _) {
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              Center(
                                child: ValueListenableBuilder(
                                  valueListenable: tracker.monitor,
                                  builder: (context, frame, _) =>
                                      _preview(state, frame),
                                ),
                              ),
                              if (tracker.active && state != Tracking.starting)
                                Positioned(
                                  left: 6,
                                  top: 6,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: const Color(0xaa000000),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      child: Text(
                                        switch (state) {
                                          Tracking.calibrating => '居中校准中',
                                          Tracking.following => '●  跟随中',
                                          Tracking.eyesClosed => 'Ⅱ  闭眼暂停',
                                          _ => '寻找人脸',
                                        },
                                        style: TextStyle(
                                          color: state == Tracking.following
                                              ? _mint
                                              : _gold,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              if (!compact)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                  child: Column(
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.adjust, size: 14, color: _mint),
                          SizedBox(width: 5),
                          Text(
                            '双眼中点',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white70,
                            ),
                          ),
                          SizedBox(width: 14),
                          Icon(Icons.add, size: 16, color: _gold),
                          SizedBox(width: 4),
                          Text(
                            '校准原点',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ValueListenableBuilder(
                        valueListenable: view,
                        builder: (context, pos, _) => Row(
                          children: [
                            Expanded(child: _axis('水平', pos.dx)),
                            const SizedBox(width: 14),
                            Expanded(child: _axis('垂直', pos.dy)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '视点移动时，近景和远景向相反方向错开。',
                        style: TextStyle(
                          color: Color(0xffafc9c3),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _axis(String label, double v) {
    final percent = (v * 100).round();
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
            Text(
              '${percent > 0 ? '+' : ''}$percent%',
              style: const TextStyle(color: _mint, fontSize: 12),
            ),
          ],
        ),
        SizedBox(
          height: 14,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(height: 2, color: Colors.white24),
              Container(height: 7, width: 1, color: Colors.white54),
              Align(
                alignment: Alignment(v, 0),
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    color: _mint,
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox.square(dimension: 9),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _preview(Tracking state, MonitorFrame? frame) {
    final cam = tracker.camera;
    final image = frame?.image;
    if (frame == null ||
        (image == null && (cam == null || !cam.value.isInitialized))) {
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                state == Tracking.unavailable
                    ? Icons.videocam_off_outlined
                    : Icons.face_retouching_natural,
                color: _mint,
                size: compact ? 24 : 36,
              ),
              const SizedBox(height: 8),
              Text(
                state == Tracking.off
                    ? '开启跟随后显示画面'
                    : state == Tracking.unavailable
                    ? '相机不可用'
                    : '正在连接摄像头…',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ],
          ),
        ),
      );
    }
    return AspectRatio(
      aspectRatio: image != null
          ? image.width / image.height
          : 1 / cam!.value.aspectRatio,
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (image != null)
              RawImage(image: image, fit: BoxFit.fill)
            else
              CameraPreview(cam!),
            CustomPaint(
              painter: FaceOverlay(frame, state == Tracking.eyesClosed),
            ),
          ],
        ),
      ),
    );
  }
}

class FaceOverlay extends CustomPainter {
  const FaceOverlay(this.data, this.closed);
  final MonitorFrame data;
  final bool closed;
  @override
  void paint(Canvas canvas, Size size) {
    final b = data.face;
    if (b == null) return;
    Offset project(Offset v) => Offset(v.dx * size.width, v.dy * size.height);
    final rect = Rect.fromPoints(
      project(b.topLeft),
      project(b.bottomRight),
    ).inflate(3);
    final color = closed ? _gold : _mint;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..color = color
      ..strokeCap = StrokeCap.round;
    final shape = RRect.fromRectAndRadius(rect, const Radius.circular(9));
    canvas.drawRRect(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.black45
        ..strokeWidth = 3,
    );
    canvas.drawRRect(shape, line);
    if (data.left != null && data.right != null) {
      final a = project(data.left!), b = project(data.right!);
      canvas.drawLine(a, b, line..strokeWidth = 1);
      for (final p in [a, b]) {
        canvas.drawCircle(p, 4, Paint()..color = Colors.black54);
        canvas.drawCircle(p, 2.5, Paint()..color = color);
      }
    }
    if (data.mid == null) return;
    final mid = project(data.mid!);
    if (data.origin != null) {
      final origin = project(data.origin!);
      line
        ..color = _gold
        ..strokeWidth = 1.6;
      canvas.drawLine(origin, mid, line);
      canvas.drawLine(
        origin - const Offset(7, 0),
        origin + const Offset(7, 0),
        line,
      );
      canvas.drawLine(
        origin - const Offset(0, 7),
        origin + const Offset(0, 7),
        line,
      );
    }
    canvas.drawCircle(mid, 5, Paint()..color = Colors.black54);
    canvas.drawCircle(
      mid,
      4,
      line
        ..color = color
        ..strokeWidth = 2,
    );
    canvas.drawCircle(mid, 1.6, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(FaceOverlay oldDelegate) =>
      oldDelegate.data != data || oldDelegate.closed != closed;
}

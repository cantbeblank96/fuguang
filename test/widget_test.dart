import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fuguang/portrait.dart';
import 'package:fuguang/tracker.dart';
import 'package:fuguang/viewer.dart';
import 'package:fuguang/scene.dart';
import 'package:fuguang/illustrations.dart';
import 'package:fuguang/monitor.dart';
import 'package:image/image.dart' as img;

void main() {
  test('双眼中点校准、限幅、闭眼暂停、短时丢失与重新捕获', () {
    final state = Viewpoint();
    for (int i = 0; i < 4; i++) {
      state.sample(const Offset(.3, .4), span: .15, timeMs: i * 50);
    }
    expect(
      state.sample(const Offset(.3, .4), span: .15, timeMs: 200),
      Tracking.following,
    );
    expect(state.position, Offset.zero);
    state.sample(const Offset(.8, .5));
    expect(state.position.dx, 1);
    expect(state.position.dy, closeTo(.38, .001));
    expect(state.sample(Offset.zero, closed: true), Tracking.eyesClosed);
    expect(state.position.dx, 1);
    expect(state.sample(null), Tracking.searching);
    expect(state.position.dx, 1);
    for (int i = 0; i < 5; i++) {
      state.sample(null);
    }
    expect(state.position, Offset.zero);
    expect(state.sample(const Offset(.7, .9), span: .15), Tracking.calibrating);
    expect(state.origin, isNull);
    expect(state.position, Offset.zero);
  });
  test('人像图保留轮廓到背景的距离，原图不被覆盖', () {
    final source = img.Image(width: 80, height: 60);
    final mask = img.Image(width: 80, height: 60, numChannels: 1);
    for (final p in source) {
      final fg = p.x >= 30 && p.x < 50;
      p.r = fg ? 200 : 10;
      mask.getPixel(p.x, p.y).r = fg ? 255 : 0;
    }
    final map = portraitMap(source, mask)!;
    expect(source.getPixel(40, 30).r, 200);
    expect(map.getPixel(40, 30).r, 255);
    expect(map.getPixel(40, 30).g, 0);
    expect(map.getPixel(5, 30).r, 0);
    expect(map.getPixel(5, 30).g, 255);
    expect(map.getPixel(27, 30).g, lessThan(map.getPixel(24, 30).g));
  });
  testWidgets('示例可以无相机拖动，松手复位', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: Viewer()));
    expect(find.text('开启跟随'), findsOneWidget);
    final surface = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is Lake,
    );
    final painter = tester.widget<CustomPaint>(surface).painter as Lake;
    final touch = await tester.startGesture(tester.getCenter(surface));
    await touch.moveBy(const Offset(110, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    expect(painter.view!.value.dx, greaterThan(0));
    await touch.up();
    await tester.pumpAndSettle();
    expect(painter.view!.value, Offset.zero);
  });
  testWidgets('蒙娜丽莎可以在窄屏和桌面打开，前景随视点移动并自动回中', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Viewer(sample: AlbumSample.monaLisa)),
    );
    expect(find.text('蒙娜丽莎'), findsOneWidget);
    expect(find.byTooltip('删除'), findsNothing);
    expect(find.text('开启跟随'), findsOneWidget);
    final surface = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is TuscanValley,
    );
    final foreground = find.descendant(
      of: find.byType(SampleArt),
      matching: find.byType(FractionalTranslation),
    );
    Offset position() =>
        tester.widget<FractionalTranslation>(foreground).translation;
    final center = position();
    final finger = await tester.startGesture(tester.getCenter(surface));
    await finger.moveBy(const Offset(88, 42));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 64));
    expect(position().dx, lessThan(center.dx));
    expect(position().dy, lessThan(center.dy));
    await finger.up();
    await tester.pumpAndSettle();
    expect(position(), center);
    tester.view.physicalSize = const Size(960, 720);
    await tester.pump();
    await tester.tap(find.text('观察窗'));
    await tester.pumpAndSettle();
    expect(find.text('跟随观察窗'), findsOneWidget);
    expect(surface, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('电脑鼠标悬停可以左右观察，离开画面后回中', (tester) async {
    tester.view.physicalSize = const Size(960, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: Viewer()));
    final surface = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is Lake,
    );
    final painter = tester.widget<CustomPaint>(surface).painter as Lake;
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer();
    final center = tester.getCenter(surface);
    for (final dx in [-120.0, 120.0]) {
      await mouse.moveTo(center + Offset(dx, 0));
      await tester.pumpAndSettle();
      expect(painter.view!.value.dx.sign, dx.sign);
    }
    await mouse.moveTo(const Offset(15, 15));
    await tester.pumpAndSettle();
    expect(painter.view!.value, Offset.zero);
    await mouse.removePointer();
  });
  testWidgets('观察窗并列、悬浮、拖动限位和收起均不启动相机', (tester) async {
    tester.view.physicalSize = const Size(960, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: Viewer()));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    expect(find.text('跟随观察窗'), findsNothing);
    await tap(find.text('观察窗'));
    expect(find.text('跟随观察窗'), findsOneWidget);
    final lake = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is Lake,
    );
    expect(
      tester.getCenter(lake).dx,
      lessThan(tester.getCenter(find.text('跟随观察窗')).dx),
    );
    await tap(find.byTooltip('切换小窗'));
    final window = find.byKey(const ValueKey('monitor-drag'));
    final old = tester.getTopLeft(window);
    await tester.drag(window, const Offset(-920, 800));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(window).dx, lessThan(old.dx));
    expect(tester.getTopLeft(window).dx, greaterThanOrEqualTo(0));
    final layout = find.byType(MonitorLayout);
    expect(
      tester.getBottomRight(window).dy,
      lessThanOrEqualTo(tester.getBottomRight(layout).dy + .01),
    );
    await tap(find.byTooltip('并列显示'));
    await tap(find.byTooltip('收起观察窗'));
    expect(find.text('观察窗'), findsOneWidget);
    expect(find.text('开启跟随'), findsOneWidget);
    tester.view.physicalSize = const Size(360, 684);
    await tester.pumpAndSettle();
    await tap(find.text('观察窗'));
    expect(window, findsOneWidget);
    await tap(find.byTooltip('并列显示'));
    expect(find.text('开启跟随后显示画面'), findsOneWidget);
    await tap(find.text('收起'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('观察窗在跟随中绘制人脸和双眼，收起后清空画面并保持跟随', (tester) async {
    final tracker = Tracker((_) {})
      ..showMonitor(true)
      ..value = Tracking.following;
    final view = ValueNotifier(Offset.zero);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.teal, BlendMode.src);
    tracker.monitor.value = MonitorFrame(
      image: recorder.endRecording().toImageSync(320, 240),
      face: const Rect.fromLTRB(.25, .2, .65, .8),
      left: const Offset(.35, .39),
      right: const Offset(.55, .39),
      mid: const Offset(.45, .39),
      origin: const Offset(.5, .4),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MonitorLayout(
            tracker: tracker,
            view: view,
            mode: MonitorMode.beside,
            change: (_) {},
            photo: const SizedBox(),
          ),
        ),
      ),
    );
    final overlay = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is FaceOverlay,
    );
    expect(overlay, findsOneWidget);
    expect(tester.getRect(overlay), tester.getRect(find.byType(RawImage)));
    tracker.value = Tracking.eyesClosed;
    await tester.pump();
    expect(find.textContaining('闭眼暂停'), findsOneWidget);
    tracker.showMonitor(false);
    await tester.pump();
    expect(overlay, findsNothing);
    expect(tracker.active, isTrue);
    await tester.pumpWidget(const SizedBox());
    tracker.dispose();
    view.dispose();
  });
  testWidgets('视差着色器可以加载并绘制', (tester) async {
    final program = await ui.FragmentProgram.fromAsset('shaders/parallax.frag');
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.red, BlendMode.src);
    final image = recorder.endRecording().toImageSync(16, 16);
    final shader = program.fragmentShader();
    for (int i = 0; i < 3; i++) {
      shader.setImageSampler(i, image);
    }
    final layers = Layers(shader, [image, image.clone()]);
    final view = ValueNotifier(const Offset(1, -1));
    await tester.pumpWidget(CustomPaint(painter: PhotoPainter(layers, view)));
    await tester.pumpWidget(const SizedBox());
    layers.dispose();
    view.dispose();
  });
}

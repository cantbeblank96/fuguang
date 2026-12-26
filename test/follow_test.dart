import 'package:flutter_test/flutter_test.dart';
import 'package:fuguang/inpaint.dart';
import 'package:fuguang/monitor.dart';
import 'package:image/image.dart' as img;
import 'package:fuguang/settings.dart';
import 'package:fuguang/tracker.dart';
import 'package:fuguang/viewer.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  void calibrate(
    Viewpoint point,
    Offset eyes, {
    int start = 0,
    double span = .16,
  }) {
    for (int i = 0; i < 6; i++) {
      expect(
        point.sample(eyes, span: span, timeMs: start + i * 33),
        Tracking.calibrating,
      );
    }
    expect(
      point.sample(eyes, span: span, timeMs: start + 198),
      Tracking.following,
    );
  }

  testWidgets('双眼中点不动也能单独触发画面缩放，重新居中恢复原比例', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: Viewer()));
    final panel = tester.widget<MonitorLayout>(find.byType(MonitorLayout));
    final tracker = panel.tracker;
    const mid = Offset(.5, .5);
    calibrate(tracker.view, mid);
    for (final (time, span, label) in [
      (240, .21, '缩放 109%'),
      (280, .12, '缩放 90%'),
    ]) {
      tracker.value = tracker.view.sample(mid, span: span, timeMs: time);
      tracker.move(tracker.view.position);
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      expect(panel.view.value, Offset.zero);
      expect(find.text(label), findsOneWidget);
    }
    tracker.center();
    await tester.pumpAndSettle();
    expect(find.text('缩放 100%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('人脸出画后边缘不会成为原点，居中停稳后再校准', () {
    final point = Viewpoint();
    calibrate(point, const Offset(.5, .4));
    point.sample(const Offset(.95, .4), span: .13, timeMs: 245);
    for (int i = 0; i < 7; i++) {
      point.sample(null, timeMs: 260 + i * 33);
    }
    expect(point.origin, isNull);
    expect(point.zoom, 1);
    for (int i = 0; i < 12; i++) {
      expect(
        point.sample(const Offset(.94, .4), span: .12, timeMs: 500 + i * 33),
        Tracking.calibrating,
      );
    }
    expect(point.origin, isNull);
    for (int i = 0; i < 8; i++) {
      point.sample(Offset(.75 - .03 * i, .4), span: .13, timeMs: 920 + i * 33);
    }
    expect(point.origin, isNull);
    calibrate(point, const Offset(.48, .4), start: 1200, span: .14);
    expect(point.origin!.dx, closeTo(.48, .001));
    expect(point.position, Offset.zero);
    expect(point.zoom, 1);
  });

  test('保持双眼中点固定，靠近放大、远离缩小，闭眼暂停且可关闭', () {
    final point = Viewpoint();
    const mid = Offset(.5, .5);
    calibrate(point, mid);
    point.sample(mid, span: .162, timeMs: 240);
    expect(point.zoom, 1);
    point.sample(mid, span: .21, timeMs: 280);
    expect(point.position, Offset.zero);
    expect(point.zoom, greaterThan(1.1));
    final held = point.zoom;
    point.sample(mid, span: .11, closed: true, timeMs: 300);
    expect(point.zoom, held);
    point.sample(mid, span: .12, timeMs: 340);
    expect(point.zoom, lessThan(.9));
    point.sample(mid, span: .42, timeMs: 400);
    expect(point.zoom, 1.24);
    final saved = FollowSettings.current;
    addTearDown(() => FollowSettings.current = saved);
    FollowSettings.current = const FollowSettings(zoom: 0);
    point.sample(mid, span: .26, timeMs: 440);
    expect(point.zoom, 1);
    point.center();
    expect(point.origin, isNull);
    expect(
      Viewpoint.eyeSpan(const Offset(0, .2), const Offset(0, .4), .75),
      closeTo(.15, .0001),
    );
  });

  test('AI 方案保持独立缓存，保留区为白色，主体与轮廓外围留有补全余量', () {
    final map = img.Image(width: 100, height: 45, numChannels: 3);
    for (final p in map) {
      p.r = p.x < 45 ? 255 : 0;
      p.g = p.x < 50 ? 0 : 200;
    }
    final mask = keepMask(map);
    expect(mask[31], 0);
    expect(mask[47], 0);
    expect(mask[80], 255);
    expect(const FollowSettings().ai, isFalse);
    expect(
      FollowSettings.fromJson(
        const FollowSettings(ai: true, zoom: 55).toJson(),
      ).ai,
      isTrue,
    );
    expect(FollowSettings.fromJson({}).zoom, 60);
  });

  test('30 帧相机有轻微抖动时不降成 15 帧，慢档不积压', () {
    final gate = FrameGate();
    final camera = List.generate(
      300,
      (i) => (i * 1e6 / 30).round() + (i.isEven ? 0 : 1000),
    );
    expect(camera.where((t) => gate.accept(t, 30)).length, 300);
    gate.reset();
    expect(camera.where((t) => gate.accept(t, 15)).length, 150);
    gate.reset();
    expect(camera.where((t) => gate.accept(t, 24)).length, 240);
    expect(gate.accept(20000000, 30), isTrue);
    expect(gate.accept(20000001, 30), isFalse);
  });
  test('静止防抖与大幅移动分开调节，按屏幕刷新周期换算', () {
    const settings = FollowSettings();
    final still = settings.blend(.001, 16666);
    final moving = settings.blend(.15, 16666);
    expect(still, lessThan(.24));
    expect(moving, greaterThan(.75));
    final half = settings.blend(.15, 8333);
    expect(1 - (1 - half) * (1 - half), closeTo(moving, .0001));
    expect(
      const FollowSettings(response: 0).blend(.15, 16666),
      lessThan(moving),
    );
    expect(
      const FollowSettings(stability: 100).blend(.001, 16666),
      lessThan(still),
    );
  });
  test('设置可以往返保存，非法选项回退或限幅', () {
    const custom = FollowSettings(
      hz: 24,
      preview: 10,
      sensitivity: 2.4,
      response: 50,
      stability: 80,
    );
    expect(FollowSettings.fromJson(custom.toJson()).toJson(), custom.toJson());
    final damaged = FollowSettings.fromJson({
      'hz': 0,
      'preview': 99,
      'sensitivity': '1.2',
      'stability': -1,
    });
    expect(damaged.hz, 30);
    expect(damaged.preview, 30);
    expect(damaged.sensitivity, 3.8);
    expect(damaged.stability, 0);
  });
  testWidgets('窄屏能调节跟随、恢复默认且取消不生效', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: Viewer()));
    await tester.tap(find.byTooltip('高级设置'));
    await tester.pumpAndSettle();
    expect(find.text('30 帧/秒'), findsOneWidget);
    await tester.tap(find.text('AI 背景补全'));
    await tester.pumpAndSettle();
    expect(find.textContaining('首次生成'), findsOneWidget);
    await tester.drag(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Slider),
          )
          .first,
      const Offset(-220, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('30 帧/秒'), findsNothing);
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(find.text('30 帧/秒'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('开启跟随'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

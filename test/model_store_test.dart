import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuguang/model_store.dart';

void main() {
  late Directory sandbox;
  const model = [2, 3, 5, 7, 11];
  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('fuguang-model-test-');
  });
  tearDown(() async {
    await sandbox.delete(recursive: true);
  });
  ModelStore make(Stream<List<int>> Function() fetch) => ModelStore(
    sandbox,
    fetch: (_) => fetch(),
    length: model.length,
    digest: sha256.convert(model).toString(),
  );

  test('首次获取校验通过才写入，已有模型在离线状态读取', () async {
    int requests = 0;
    final store = make(() async* {
      if (++requests > 1) throw const SocketException('offline');
      yield model.sublist(0, 2);
      yield model.sublist(2);
    });
    final progress = <double>[];
    expect(await store.load(progress: progress.add), model);
    expect(progress, [0.0, .4, 1.0]);
    expect(await store.load(), model);
    expect(requests, 1);
    expect(sandbox.listSync().length, 1);
  });
  test('内容损坏、文件不完整和意外超长时均不使用，重试可恢复', () async {
    for (final invalid in [
      [1, 2, 3, 4, 5],
      [2, 3],
      [...model, 0],
    ]) {
      final store = make(() => Stream.value(invalid));
      await expectLater(store.load(), throwsFormatException);
      expect(sandbox.listSync(), isEmpty);
    }
    final store = make(() => Stream.value(model));
    await store.file.writeAsBytes([1, 2, 3, 4, 5]);
    expect(await store.load(), model);
    expect(await store.file.readAsBytes(), model);
  });
  test('传输中断不会留下不可用的权重，下一次可以重试', () async {
    final store = make(() async* {
      yield [2, 3];
      throw const SocketException('offline');
    });
    await expectLater(store.load(), throwsA(isA<SocketException>()));
    expect(sandbox.listSync(), isEmpty);
    expect(await make(() => Stream.value(model)).load(), model);
  });
  test('GitHub 中断或校验失败则从上游重下，成功后离线复用', () async {
    for (final interrupted in [true, false]) {
      final requests = <Uri>[];
      final store = ModelStore(
        sandbox,
        fetch: (url) async* {
          final uri = Uri.parse(url);
          requests.add(uri);
          if (uri.host == 'github.com') {
            if (interrupted) {
              yield [1, 2];
              throw const SocketException('connection closed');
            }
            yield [1, 2, 3, 4, 5];
            return;
          }
          yield model;
        },
        length: model.length,
        digest: sha256.convert(model).toString(),
      );
      expect(await store.load(), model);
      expect(await store.load(), model);
      expect(requests.map((u) => u.host), ['github.com', 'huggingface.co']);
      expect(
        requests.first.path,
        '/cantbeblank96/fuguang/releases/download/migan-v2/migan_pipeline_v2.onnx',
      );
      expect(sandbox.listSync().length, 1);
      await store.file.delete();
    }
  });
}

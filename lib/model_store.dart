import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'windows_proxy.dart';

const _override = String.fromEnvironment('FUGUANG_MODEL_URL');
// A custom build may require all downloads to stay on its own server.
const _sources = _override != ''
    ? [_override]
    : [
        'https://github.com/cantbeblank96/fuguang/releases/download/migan-v2/migan_pipeline_v2.onnx',
        'https://huggingface.co/andraniksargsyan/migan/resolve/406830d0fa60666da0071c342ad2fbc8f30c5c64/migan_pipeline_v2.onnx',
      ];
const _hash =
    '6f1f3530a1a2324b19752018ce756088b07973cda8d7d890034ace5c8a48c40b';
const _size = 28079181;

Stream<List<int>> _fetchModel(String source) async* {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    if (Platform.isWindows) {
      final proxy = windowsProxy();
      if (proxy != null) {
        client.findProxy = (uri) {
          final env = HttpClient.findProxyFromEnvironment(uri);
          return env == 'DIRECT' ? 'PROXY $proxy' : env;
        };
      }
    }
    var url = Uri.parse(source);
    for (int i = 0; i <= 5; i++) {
      if (url.scheme != 'https' ||
          url.host.isEmpty ||
          url.userInfo.isNotEmpty) {
        throw const FormatException('Invalid model URL');
      }
      final request = await client
          .getUrl(url)
          .timeout(const Duration(seconds: 20));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (response.isRedirect && location != null) {
        url = url.resolve(location);
        await response.drain<void>().timeout(const Duration(seconds: 10));
        continue;
      }
      if (response.statusCode != 200 ||
          (response.contentLength >= 0 && response.contentLength != _size)) {
        throw HttpException('Invalid model response (${response.statusCode})');
      }
      yield* response.timeout(const Duration(seconds: 30));
      return;
    }
    throw const HttpException('Too many model redirects');
  } finally {
    client.close(force: true);
  }
}

// Hashing the 28 MB model must not block camera updates. Read the file once
// and pass the verified bytes back to the caller, not a mutable path.
Future<Uint8List?> _verified(String path, int length, String digest) async {
  final f = File(path);
  if (!await f.exists() || await f.length() != length) return null;
  return Isolate.run(() {
    final data = File(path).readAsBytesSync();
    return data.length == length && sha256.convert(data).toString() == digest
        ? data
        : null;
  });
}

class ModelStore {
  ModelStore(
    this.directory, {
    this.fetch = _fetchModel,
    this.length = _size,
    this.digest = _hash,
  });
  final Directory directory;
  final Stream<List<int>> Function(String source) fetch;
  final int length;
  final String digest;
  File get file => File('${directory.path}/migan-v2.onnx');
  Future<Uint8List> load({void Function(double)? progress}) async {
    final ready = await _verified(file.path, length, digest);
    if (ready != null) return ready;
    await directory.create(recursive: true);
    for (final source in _sources) {
      try {
        return await _download(source, progress);
      } on FileSystemException {
        // Switching hosts cannot fix a local storage problem.
        rethrow;
      } on Exception {
        if (source == _sources.last) rethrow;
      }
    }
    throw StateError('No model source configured');
  }

  Future<Uint8List> _download(
    String source,
    void Function(double)? progress,
  ) async {
    // Each attempt starts with an empty file. Never combine two responses.
    final tmp = File('${file.path}.part');
    try {
      progress?.call(0);
      final output = await tmp.open(mode: FileMode.write);
      int count = 0;
      try {
        await for (final chunk in fetch(source)) {
          count += chunk.length;
          if (count > length) throw const FormatException('Model too large');
          await output.writeFrom(chunk);
          progress?.call(count / length);
        }
        await output.flush();
      } finally {
        await output.close();
      }
      final bytes = await _verified(tmp.path, length, digest);
      if (bytes == null) throw const FormatException('Invalid model download');
      await tmp.rename(file.path);
      return bytes;
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }
}

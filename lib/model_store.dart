import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'windows_proxy.dart';

const _url = String.fromEnvironment(
  'FUGUANG_MODEL_URL',
  defaultValue:
      'https://huggingface.co/andraniksargsyan/migan/resolve/406830d0fa60666da0071c342ad2fbc8f30c5c64/migan_pipeline_v2.onnx',
);
const _hash =
    '6f1f3530a1a2324b19752018ce756088b07973cda8d7d890034ace5c8a48c40b';
const _size = 28079181;

Stream<List<int>> _fetchModel() async* {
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
    var url = Uri.parse(_url);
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
  final Stream<List<int>> Function() fetch;
  final int length;
  final String digest;
  File get file => File('${directory.path}/migan-v2.onnx');
  Future<Uint8List> load({void Function(double)? progress}) async {
    final ready = await _verified(file.path, length, digest);
    if (ready != null) return ready;
    await directory.create(recursive: true);
    // An interrupted download never replaces a usable model. Generation
    // jobs are serialized by the caller. Reuse the partial file after a crash.
    final tmp = File('${file.path}.part');
    try {
      progress?.call(0);
      final output = await tmp.open(mode: FileMode.write);
      int count = 0;
      try {
        await for (final chunk in fetch()) {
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

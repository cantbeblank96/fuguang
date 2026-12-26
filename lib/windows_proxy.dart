import 'dart:ffi';
import 'package:ffi/ffi.dart';

// WINHTTP_CURRENT_USER_IE_PROXY_CONFIG. Dart's HttpClient honors environment
// variables but not the user's Windows static proxy setting.
final class _Config extends Struct {
  @Int32()
  external int autoDetect;
  external Pointer<Utf16> script;
  external Pointer<Utf16> proxy;
  external Pointer<Utf16> bypass;
}

String? windowsProxy() {
  final read = DynamicLibrary.open('winhttp.dll')
      .lookupFunction<
        Int32 Function(Pointer<_Config>),
        int Function(Pointer<_Config>)
      >('WinHttpGetIEProxyConfigForCurrentUser');
  final free = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('GlobalFree');
  final config = calloc<_Config>();
  try {
    if (read(config) == 0 || config.ref.proxy == nullptr) return null;
    final entries = config.ref.proxy.toDartString().split(';');
    for (final entry in entries) {
      final parts = entry.trim().split('=');
      if (parts.length > 1 && parts.first.toLowerCase() != 'https') continue;
      final proxy = parts.last.trim().replaceFirst(RegExp('^http://'), '');
      if (RegExp(r'^[A-Za-z0-9._-]+:[0-9]{1,5}$').hasMatch(proxy)) return proxy;
    }
    return null;
  } finally {
    for (final ptr in [
      config.ref.script,
      config.ref.proxy,
      config.ref.bypass,
    ]) {
      if (ptr != nullptr) free(ptr.cast());
    }
    calloc.free(config);
  }
}

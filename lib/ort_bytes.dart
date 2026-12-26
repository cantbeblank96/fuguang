import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:onnxruntime_v2/onnxruntime_v2.dart';
// The pinned plugin's value getter builds nested lists of boxed integers.
// Use its generated C types to copy a checked uint8 output in one operation.
// ignore: implementation_imports
import 'package:onnxruntime_v2/src/bindings/onnxruntime_bindings_generated.dart'
    as ort;

typedef _Info = ort.OrtTensorTypeAndShapeInfo;
typedef _Status = ort.OrtStatusPtr;

Uint8List copyRgb(OrtValue tensor, int length) => using((arena) {
  final api = OrtEnv.instance.ortApiPtr.ref;
  final info = arena<Pointer<_Info>>();
  final count = arena<Size>();
  final kind = arena<Int32>();
  final bytes = arena<Pointer<Void>>();
  OrtStatus.checkOrtStatus(
    api.GetTensorTypeAndShape.asFunction<
      _Status Function(Pointer<ort.OrtValue>, Pointer<Pointer<_Info>>)
    >()(tensor.ptr, info),
  );
  try {
    OrtStatus.checkOrtStatus(
      api.GetTensorElementType.asFunction<
        _Status Function(Pointer<_Info>, Pointer<Int32>)
      >()(info.value, kind),
    );
    OrtStatus.checkOrtStatus(
      api.GetTensorShapeElementCount.asFunction<
        _Status Function(Pointer<_Info>, Pointer<Size>)
      >()(info.value, count),
    );
    if (kind.value !=
            ort.ONNXTensorElementDataType.ONNX_TENSOR_ELEMENT_DATA_TYPE_UINT8 ||
        count.value != length) {
      throw const FormatException('Unexpected MI-GAN output');
    }
    OrtStatus.checkOrtStatus(
      api.GetTensorMutableData.asFunction<
        _Status Function(Pointer<ort.OrtValue>, Pointer<Pointer<Void>>)
      >()(tensor.ptr, bytes),
    );
    return Uint8List.fromList(bytes.value.cast<Uint8>().asTypedList(length));
  } finally {
    api.ReleaseTensorTypeAndShapeInfo.asFunction<
      void Function(Pointer<_Info>)
    >()(info.value);
  }
});

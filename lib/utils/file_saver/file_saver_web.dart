import 'dart:js_interop';
import 'dart:typed_data';

@JS('ngamDownloadFileBytes')
external JSBoolean? _jsDownloadFileBytes(
  JSUint8Array bytes,
  JSString fileName,
  JSString mimeType,
);

Future<String?> saveAndDownloadFile({
  required Uint8List bytes,
  required String fileName,
  String? mimeType,
}) async {
  final mime = mimeType ?? _resolveMimeType(fileName);
  try {
    _jsDownloadFileBytes(bytes.toJS, fileName.toJS, mime.toJS);
  } catch (_) {}
  return 'Downloads';
}

String _resolveMimeType(String fileName) {
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.csv')) {
    return 'text/csv;charset=utf-8';
  } else if (lower.endsWith('.xlsx')) {
    return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  } else if (lower.endsWith('.pdf')) {
    return 'application/pdf';
  } else if (lower.endsWith('.png')) {
    return 'image/png';
  } else if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
    return 'image/jpeg';
  } else if (lower.endsWith('.txt')) {
    return 'text/plain;charset=utf-8';
  }
  return 'application/octet-stream';
}

import 'dart:js_interop';

@JS('ngamReloadPwa')
external void _jsNgamReloadPwa(JSString versionTag);

@JS('window.location.reload')
external void _jsWindowReload();

void reloadWebPwaImpl([String? versionTag]) {
  final ver = (versionTag != null && versionTag.isNotEmpty)
      ? versionTag
      : DateTime.now().millisecondsSinceEpoch.toString();

  try {
    _jsNgamReloadPwa(ver.toJS);
    return;
  } catch (_) {}

  try {
    _jsWindowReload();
  } catch (_) {}
}

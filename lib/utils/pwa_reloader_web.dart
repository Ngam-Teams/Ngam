import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('ngamReloadPwa')
external void _jsNgamReloadPwa(JSString versionTag);

@JS('window')
external JSObject get _window;

@JS('window.location')
external JSObject get _location;

void reloadWebPwaImpl([String? versionTag]) {
  final base = (versionTag != null && versionTag.isNotEmpty)
      ? versionTag
      : 'latest';
  // Always append a unique millisecond nonce so destination URL is strictly
  // different from window.location.href (prevents no-op location.replace).
  final uniqueTag = '${base}_${DateTime.now().millisecondsSinceEpoch}';

  try {
    if (_window.hasProperty('ngamReloadPwa'.toJS).toDart) {
      _jsNgamReloadPwa(uniqueTag.toJS);
      return;
    }
  } catch (_) {}

  // Fallback for older cached index.html without window.ngamReloadPwa:
  // Force full navigation with a unique _v query parameter.
  try {
    final href = (_location.getProperty('href'.toJS) as JSString?)?.toDart;
    if (href != null && href.isNotEmpty) {
      final uri = Uri.parse(href);
      final params = Map<String, String>.from(uri.queryParameters);
      params['_v'] = uniqueTag;
      final target = uri.replace(queryParameters: params).toString();
      _location.callMethod('replace'.toJS, target.toJS);
      return;
    }
  } catch (_) {}

  try {
    _location.callMethod('reload'.toJS);
  } catch (_) {}
}

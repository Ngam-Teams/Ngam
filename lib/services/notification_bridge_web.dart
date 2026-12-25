import 'dart:js_interop';

@JS('isNotificationSupported')
external JSBoolean? _jsIsNotificationSupported();

@JS('getNotificationPermission')
external JSString? _jsGetNotificationPermission();

@JS('requestNotificationPermissionPromise')
external JSPromise<JSString?>? _jsRequestNotificationPermissionPromise();

@JS('showWebPushNotification')
external void _jsShowWebPushNotification(
  JSString title,
  JSString body,
  JSString tag,
  JSString icon,
  JSString url,
);

Future<bool> isWebNotificationSupported() async {
  try {
    return _jsIsNotificationSupported()?.toDart ?? false;
  } catch (_) {
    return false;
  }
}

Future<String> getWebNotificationPermission() async {
  try {
    return _jsGetNotificationPermission()?.toDart ?? 'unsupported';
  } catch (_) {
    return 'unsupported';
  }
}

Future<String> requestWebNotificationPermission() async {
  try {
    final promise = _jsRequestNotificationPermissionPromise();
    if (promise == null) return 'denied';
    final res = await promise.toDart;
    return res?.toDart ?? 'denied';
  } catch (_) {
    return 'denied';
  }
}

void showWebNotification({
  required String title,
  String? body,
  String? tag,
  String? icon,
  String? url,
}) {
  try {
    _jsShowWebPushNotification(
      title.toJS,
      (body ?? '').toJS,
      (tag ?? '').toJS,
      (icon ?? 'favicon.png').toJS,
      (url ?? '').toJS,
    );
  } catch (_) {}
}

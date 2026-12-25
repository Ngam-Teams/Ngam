import 'dart:js_interop';

@JS('__ngamStopAllCameras')
external void _jsStopAllCameras();

void _invokeJsCameraStop() {
  try {
    _jsStopAllCameras();
  } catch (_) {}
}

void stopAllWebCameraStreams({bool scheduleDelayedSweep = true}) {
  _invokeJsCameraStop();
  if (scheduleDelayedSweep) {
    Future<void>.delayed(const Duration(milliseconds: 250), _invokeJsCameraStop);
    Future<void>.delayed(const Duration(milliseconds: 750), _invokeJsCameraStop);
  }
}

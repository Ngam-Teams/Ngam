// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'dart:js' as js;

void _invokeJsCameraStop() {
  try {
    if (js.context.hasProperty('__ngamStopAllCameras')) {
      js.context.callMethod('__ngamStopAllCameras');
    }
  } catch (_) {}
  try {
    final videos = html.document.querySelectorAll('video');
    for (final node in videos) {
      if (node is html.VideoElement) {
        final src = node.srcObject;
        if (src is html.MediaStream) {
          for (final track in src.getTracks()) {
            try {
              track.stop();
            } catch (_) {}
          }
          try {
            node.pause();
          } catch (_) {}
          node.srcObject = null;
        }
      }
    }
  } catch (_) {}
}

void stopAllWebCameraStreams({bool scheduleDelayedSweep = true}) {
  _invokeJsCameraStop();
  if (scheduleDelayedSweep) {
    Future<void>.delayed(const Duration(milliseconds: 250), _invokeJsCameraStop);
    Future<void>.delayed(const Duration(milliseconds: 750), _invokeJsCameraStop);
  }
}

// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

/// Explicitly stops all active MediaStreamTrack instances attached to any <video>
/// element in the DOM so the browser camera hardware & LED turn off immediately.
void _sweepDomVideoStreams() {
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
  _sweepDomVideoStreams();
  if (scheduleDelayedSweep) {
    // Catch any in-flight getUserMedia() promise that resolves just after navigating back.
    Future<void>.delayed(const Duration(milliseconds: 350), _sweepDomVideoStreams);
    Future<void>.delayed(const Duration(milliseconds: 900), _sweepDomVideoStreams);
  }
}

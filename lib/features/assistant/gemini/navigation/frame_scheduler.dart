import 'frame_source.dart';

class FrameScheduler {
  RawFrame? _pending;
  bool busy = false;
  bool active = true;
  int intervalMs = 1000;
  int? _lastDispatch;
  int blockedUntil = 0;
  int _failures = 0;
  int offered = 0;
  int selected = 0;
  int skipped = 0;

  void offer(RawFrame frame) {
    if (!active) return;
    offered++;
    if (_pending != null) skipped++;
    _pending = frame;
  }

  RawFrame? take(int nowMs) {
    if (!active ||
        busy ||
        nowMs < blockedUntil ||
        (_lastDispatch != null && nowMs - _lastDispatch! < intervalMs)) {
      return null;
    }
    final frame = _pending;
    _pending = null;
    if (frame == null) return null;
    if (nowMs - frame.capturedMs > 400) {
      skipped++;
      return null;
    }
    busy = true;
    _lastDispatch = nowMs;
    selected++;
    return frame;
  }

  void complete() {
    busy = false;
  }

  void success() {
    _failures = 0;
  }

  void backoff(int nowMs, {int? retryAfterMs}) {
    _failures++;
    final base = (1000 * (1 << (_failures - 1).clamp(0, 5))).clamp(1000, 30000);
    blockedUntil =
        nowMs +
        (retryAfterMs != null && retryAfterMs > base ? retryAfterMs : base);
  }

  void cancelSession() {
    active = false;
    _pending = null;
  }
}

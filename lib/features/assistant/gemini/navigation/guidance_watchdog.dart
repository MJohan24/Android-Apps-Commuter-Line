class GuidanceWatchdog {
  int? lastCameraMs;
  String? failure(int nowMs) =>
      lastCameraMs == null || nowMs - lastCameraMs! >= 600
      ? 'camera_stale'
      : null;
}

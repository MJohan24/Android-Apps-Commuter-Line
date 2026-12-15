import 'dart:typed_data';

class PixelPlane {
  const PixelPlane(this.bytes, this.rowStride, this.pixelStride);
  final Uint8List bytes;
  final int rowStride;
  final int pixelStride;
}

class RawFrame {
  const RawFrame({
    required this.id,
    required this.sessionId,
    required this.capturedMs,
    required this.width,
    required this.height,
    required this.rotation,
    required this.format,
    required this.planes,
  });
  final int id;
  final int sessionId;
  final int capturedMs;
  final int width;
  final int height;
  final int rotation;
  final String format;
  final List<PixelPlane> planes;
}

class CameraFrame {
  const CameraFrame({
    required this.id,
    required this.sessionId,
    required this.capturedMs,
    required this.jpeg,
    required this.width,
    required this.height,
  });
  final int id;
  final int sessionId;
  final int capturedMs;
  final Uint8List jpeg;
  final int width;
  final int height;
}

abstract interface class FrameSource {
  Stream<RawFrame> get frames;
  Future<void> start();
  Future<void> stop();
}

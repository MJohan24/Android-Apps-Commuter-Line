import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'frame_source.dart';

class EncodedPixels {
  const EncodedPixels(this.jpeg, this.width, this.height);
  final Uint8List jpeg;
  final int width;
  final int height;
}

EncodedPixels encodePixels(RawFrame raw, {int longEdge = 768}) {
  if (raw.width < 1 ||
      raw.height < 1 ||
      raw.planes.isEmpty ||
      ![0, 90, 180, 270].contains(raw.rotation)) {
    throw const FormatException('Unsupported camera frame.');
  }
  final image = img.Image(width: raw.width, height: raw.height);
  final planes = raw.planes;
  int sample(PixelPlane plane, int x, int y) =>
      plane.bytes[y * plane.rowStride + x * plane.pixelStride];
  for (var y = 0; y < raw.height; y++) {
    for (var x = 0; x < raw.width; x++) {
      if (raw.format == 'bgra8888') {
        final p = planes.first;
        final offset = y * p.rowStride + x * 4;
        image.setPixelRgb(
          x,
          y,
          p.bytes[offset + 2],
          p.bytes[offset + 1],
          p.bytes[offset],
        );
      } else if (raw.format == 'yuv420' && planes.length == 3 ||
          raw.format == 'nv21' && planes.length == 1) {
        final luminance = sample(planes.first, x, y);
        final int u;
        final int v;
        if (planes.length == 3) {
          u = sample(planes[1], x ~/ 2, y ~/ 2) - 128;
          v = sample(planes[2], x ~/ 2, y ~/ 2) - 128;
        } else {
          final stride = planes.first.rowStride;
          final index = stride * raw.height + (y ~/ 2) * stride + (x ~/ 2) * 2;
          v = planes.first.bytes[index] - 128;
          u = planes.first.bytes[index + 1] - 128;
        }
        final c = math.max(0, luminance - 16);
        image.setPixelRgb(
          x,
          y,
          ((298 * c + 409 * v + 128) >> 8).clamp(0, 255),
          ((298 * c - 100 * u - 208 * v + 128) >> 8).clamp(0, 255),
          ((298 * c + 516 * u + 128) >> 8).clamp(0, 255),
        );
      } else {
        throw const FormatException('Camera format not supported.');
      }
    }
  }
  var upright = raw.rotation == 0
      ? image
      : img.copyRotate(image, angle: raw.rotation);
  final scale = math.min(
    1.0,
    longEdge / math.max(upright.width, upright.height),
  );
  if (scale < 1) {
    upright = img.copyResize(
      upright,
      width: (upright.width * scale).round(),
      height: (upright.height * scale).round(),
    );
  }
  return EncodedPixels(
    img.encodeJpg(upright, quality: 75),
    upright.width,
    upright.height,
  );
}

Future<CameraFrame> encodeFrame(RawFrame raw) async {
  final pixels = await Isolate.run(() => encodePixels(raw));
  return CameraFrame(
    id: raw.id,
    sessionId: raw.sessionId,
    capturedMs: raw.capturedMs,
    jpeg: pixels.jpeg,
    width: pixels.width,
    height: pixels.height,
  );
}

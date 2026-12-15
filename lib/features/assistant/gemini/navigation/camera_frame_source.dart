import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'frame_source.dart';

/// Copies at most five frames/second; no camera buffer escapes the callback.
class CameraFrameSource implements FrameSource {
  CameraFrameSource(this.sessionId, this.nowMs);
  final int sessionId;
  final int Function() nowMs;
  final _frames = StreamController<RawFrame>.broadcast();
  CameraController? controller;
  bool _closed = false;
  int _last = -200;
  int _id = 0;
  @override
  Stream<RawFrame> get frames => _frames.stream;
  @override
  Future<void> start() async {
    final cameras = await availableCameras();
    if (_closed) return;
    final rear = cameras.where(
      (c) => c.lensDirection == CameraLensDirection.back,
    );
    if (rear.isEmpty) throw StateError('Rear camera unavailable');
    final camera = CameraController(
      rear.first,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.yuv420,
    );
    controller = camera;
    camera.addListener(() {
      if (!_closed && camera.value.hasError) {
        _frames.addError(StateError('Camera disconnected'));
      }
    });
    await camera.initialize();
    if (_closed) {
      await camera.dispose();
      return;
    }
    await camera.startImageStream((image) {
      if (_closed) return;
      final now = nowMs();
      if (now - _last < 200) return;
      _last = now;
      final angle = switch (camera.value.deviceOrientation) {
        DeviceOrientation.portraitUp => 0,
        DeviceOrientation.landscapeLeft => 90,
        DeviceOrientation.portraitDown => 180,
        DeviceOrientation.landscapeRight => 270,
      };
      _frames.add(
        RawFrame(
          id: ++_id,
          sessionId: sessionId,
          capturedMs: now,
          width: image.width,
          height: image.height,
          rotation: (rear.first.sensorOrientation - angle + 360) % 360,
          format: image.format.group.name,
          planes: image.planes
              .map(
                (p) => PixelPlane(
                  Uint8List.fromList(p.bytes),
                  p.bytesPerRow,
                  p.bytesPerPixel ?? 1,
                ),
              )
              .toList(),
        ),
      );
    });
  }

  @override
  Future<void> stop() async {
    if (_closed) return;
    _closed = true;
    final camera = controller;
    controller = null;
    if (camera != null && camera.value.isInitialized) {
      if (camera.value.isStreamingImages) await camera.stopImageStream();
      await camera.dispose();
    }
    await _frames.close();
  }
}

import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import '../../domain/models/yolo_observation.dart';
import '../../domain/services/tactile_direction_reader.dart';

enum YoloExperimentStatus {
  idle,
  loading,
  waiting,
  active,
  stale,
  unavailable,
  unsupportedFormat,
  failed,
  stopped,
}

class YoloExperimentController extends ChangeNotifier
    with WidgetsBindingObserver {
  final MethodChannel _channel = const MethodChannel(
    'kai_access/yolo_experiment',
  );
  final Stopwatch _clock = Stopwatch()..start();
  final window = YoloObservationWindow();
  final directionReader = TactileDirectionReader();
  TactileDirection get direction => directionReader.value;
  CameraController? _camera;
  Timer? _watchdog;
  bool _busy = false, _disposed = false, _running = false;
  Future<void>? _stopping;
  YoloExperimentStatus status = YoloExperimentStatus.idle;
  int accepted = 0, stale = 0;
  bool get running => _running;
  Duration get age => window.capturedAt == null
      ? Duration.zero
      : _clock.elapsed - window.capturedAt!;

  YoloExperimentController() {
    WidgetsBinding.instance.addObserver(this);
  }
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    if (_running || _disposed) return;
    await _stopping;
    final generation = window.beginSession();
    directionReader.reset();
    _running = true;
    status = YoloExperimentStatus.loading;
    _notify();
    try {
      if (!Platform.isAndroid) {
        throw UnsupportedError('Eksperimen ini khusus Android.');
      }
      final loaded = await _channel.invokeMapMethod<Object?, Object?>('load');
      if (loaded?['researchOnly'] != true ||
          loaded?['movementEnabled'] != false) {
        throw StateError('Kontrak eksperimen tidak valid.');
      }
      if (_disposed || generation != window.session) return;
      final cameras = await availableCameras();
      if (_disposed || generation != window.session) return;
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      final camera = CameraController(
        back,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.nv21,
      );
      _camera = camera;
      await camera.initialize();
      if (_disposed || generation != window.session) return;
      await camera.lockCaptureOrientation(DeviceOrientation.portraitUp);
      await camera.startImageStream((image) => _process(image, generation));
      if (_disposed || generation != window.session) return;
      _watchdog = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (window.expire(_clock.elapsed)) {
          directionReader.reset();
          status = YoloExperimentStatus.stale;
        }
        _notify();
      });
      status = YoloExperimentStatus.waiting;
      _notify();
    } on Object {
      if (_disposed || generation != window.session) return;
      await stop();
      status = YoloExperimentStatus.unavailable;
      _notify();
    }
  }

  Future<void> _process(CameraImage image, int generation) async {
    if (_busy || !_running || _disposed || generation != window.session) return;
    if (image.planes.length != 1 ||
        image.planes.first.bytesPerRow != image.width ||
        image.planes.first.bytes.length !=
            image.width * image.height * 3 ~/ 2) {
      await stop();
      status = YoloExperimentStatus.unsupportedFormat;
      _notify();
      return;
    }
    _busy = true;
    final captured = _clock.elapsed;
    try {
      final result = await _channel.invokeMapMethod<Object?, Object?>('infer', {
        'bytes': Uint8List.fromList(image.planes.first.bytes),
        'width': image.width,
        'height': image.height,
        'rotation': _camera?.description.sensorOrientation ?? 0,
      });
      if (_disposed || !_running || generation != window.session) return;
      final observation = YoloObservation.fromNative(result!);
      if (window.accept(generation, captured, _clock.elapsed, observation)) {
        accepted++;
        directionReader.update(observation);
        status = YoloExperimentStatus.active;
      } else {
        stale++;
        directionReader.reset();
        status = YoloExperimentStatus.stale;
      }
      _notify();
    } on Object {
      if (!_disposed && generation == window.session) {
        await stop();
        status = YoloExperimentStatus.failed;
        _notify();
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> stop() {
    if (_stopping != null) return _stopping!;
    _running = false;
    window.beginSession();
    directionReader.reset();
    _watchdog?.cancel();
    _watchdog = null;
    status = YoloExperimentStatus.stopped;
    _notify();
    final camera = _camera;
    _camera = null;
    final future = _release(camera);
    _stopping = future;
    return future.whenComplete(() {
      _stopping = null;
    });
  }

  Future<void> _release(CameraController? camera) async {
    try {
      await camera?.dispose();
    } on Object {
      /* Already released. */
    }
    try {
      await _channel.invokeMethod<void>('close');
    } on Object {
      /* Fail closed. */
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Inactive may be the permission dialog; only actual background stops.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(stop());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(stop());
    super.dispose();
  }
}

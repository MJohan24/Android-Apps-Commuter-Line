import 'dart:typed_data';

/// Observation only. Deliberately has no movement cue or metric distance.
class YoloObservation {
  const YoloObservation({
    required this.png,
    required this.width,
    required this.height,
    required this.objects,
    required this.persons,
    required this.tactile,
    required this.processingMs,
    this.tactileMask,
    this.maskWidth = 0,
    this.maskHeight = 0,
  });
  final Uint8List png;
  final int width, height, objects, persons, tactile, processingMs;
  final Uint8List? tactileMask;
  final int maskWidth, maskHeight;

  factory YoloObservation.fromNative(Map<Object?, Object?> data) {
    if (data['researchOnly'] != true || data['movementEnabled'] != false) {
      throw const FormatException('Not an observation-only result');
    }
    int number(String key) {
      final value = data[key];
      if (value is! int || value < 0) throw FormatException('Invalid $key');
      return value;
    }

    final png = data['png'];
    final width = number('width'), height = number('height');
    final objects = number('objects'), persons = number('persons');
    if (png is! Uint8List ||
        png.isEmpty ||
        width == 0 ||
        height == 0 ||
        persons > objects) {
      throw const FormatException('Invalid observation');
    }
    final mask = data['tactileMask'];
    final mw = data['maskWidth'], mh = data['maskHeight'];
    final validMask =
        mask is Uint8List &&
        mw is int &&
        mh is int &&
        mw > 0 &&
        mw <= 160 &&
        mh > 0 &&
        mh <= 160 &&
        mask.length == mw * mh &&
        mask.every((v) => v == 0 || v == 1);
    return YoloObservation(
      png: png,
      width: width,
      height: height,
      objects: objects,
      persons: persons,
      tactile: number('tactile'),
      processingMs: number('processingMs'),
      tactileMask: validMask ? mask : null,
      maskWidth: validMask ? mw : 0,
      maskHeight: validMask ? mh : 0,
    );
  }
}

/// Monotonic session guard prevents stale/background results from resurfacing.
class YoloObservationWindow {
  static const maxAge = Duration(seconds: 2);
  int session = 0;
  Duration? capturedAt;
  YoloObservation? value;
  int beginSession() {
    clear();
    return ++session;
  }

  void clear() {
    value = null;
    capturedAt = null;
  }

  bool accept(
    int generation,
    Duration capture,
    Duration now,
    YoloObservation result,
  ) {
    if (generation != session || now < capture || now - capture >= maxAge) {
      return false;
    }
    capturedAt = capture;
    value = result;
    return true;
  }

  bool expire(Duration now) {
    if (capturedAt != null &&
        (now < capturedAt! || now - capturedAt! >= maxAge)) {
      clear();
      return true;
    }
    return false;
  }
}

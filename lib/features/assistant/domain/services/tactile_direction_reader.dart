import 'dart:math' as math;
import '../models/yolo_observation.dart';

enum TactileDirection { unreadable, straight, left, right }

/// Image-space observation only, never a movement permission or route choice.
class TactileDirectionReader {
  TactileDirection _candidate = TactileDirection.unreadable;
  int _matches = 0;
  TactileDirection value = TactileDirection.unreadable;

  void reset() {
    _candidate = value = TactileDirection.unreadable;
    _matches = 0;
  }

  TactileDirection update(YoloObservation observation) {
    final next = read(observation);
    if (next == TactileDirection.unreadable) {
      reset();
    } else {
      _matches = next == _candidate ? _matches + 1 : 1;
      _candidate = next;
      value = _matches >= 3 ? next : TactileDirection.unreadable;
    }
    return value;
  }

  static TactileDirection read(YoloObservation observation) {
    final mask = observation.tactileMask;
    final w = observation.maskWidth, h = observation.maskHeight;
    if (mask == null ||
        w < 8 ||
        h < 8 ||
        mask.length != w * h ||
        observation.tactile == 0) {
      return TactileDirection.unreadable;
    }
    final centers = <double>[];
    final rows = <int>[];
    final start = (h * .35).round(), end = (h * .85).floor();
    for (var y = start; y <= end; y++) {
      var first = -1, last = -1, runs = 0;
      var inside = false;
      for (var x = 0; x < w; x++) {
        final on = mask[y * w + x] == 1;
        if (on && !inside) runs++;
        inside = on;
        if (on) {
          if (first < 0) first = x;
          last = x;
        }
      }
      // Empty rows break continuity; multiple runs/very wide regions are ambiguous.
      if (runs != 1 || last - first + 1 < 2 || last - first + 1 > w * .4) {
        return TactileDirection.unreadable;
      }
      centers.add((first + last) / 2);
      rows.add(y);
    }
    if (centers.length < 4) return TactileDirection.unreadable;
    final meanY = rows.reduce((a, b) => a + b) / rows.length;
    final meanX = centers.reduce((a, b) => a + b) / centers.length;
    var covariance = 0.0, variance = 0.0;
    for (var i = 0; i < rows.length; i++) {
      covariance += (rows[i] - meanY) * (centers[i] - meanX);
      variance += math.pow(rows[i] - meanY, 2);
    }
    final slope = covariance / variance;
    for (var i = 0; i < rows.length; i++) {
      if ((centers[i] - (meanX + slope * (rows[i] - meanY))).abs() > w * .06) {
        return TactileDirection.unreadable;
      }
    }
    // y points down; reverse to describe from near (bottom) toward far (top).
    final angle = math.atan(-slope) * 180 / math.pi;
    if (angle.abs() > 60) return TactileDirection.unreadable;
    if (angle.abs() <= 12) return TactileDirection.straight;
    return angle < 0 ? TactileDirection.left : TactileDirection.right;
  }
}

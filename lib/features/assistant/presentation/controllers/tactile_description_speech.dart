import 'package:flutter/services.dart';

abstract interface class TactileDescriptionSpeechPort {
  Future<void> stop();
  Future<void> speak(String text, String locale);
}

class NativeTactileDescriptionSpeech implements TactileDescriptionSpeechPort {
  const NativeTactileDescriptionSpeech();
  static const _channel = MethodChannel('kai_access/native_tts');
  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');
  @override
  Future<void> speak(String text, String locale) => _channel.invokeMethod<void>(
    'speak',
    {'text': text, 'locale': locale, 'rate': .45},
  );
}

/// Latest description only. Does not lock camera/navigation on audio failure.
class TactileDescriptionSpeech {
  TactileDescriptionSpeech({
    required this.port,
    required this.now,
    required this.onFailure,
  });
  final TactileDescriptionSpeechPort port;
  final Duration Function() now;
  final void Function(bool failed) onFailure;
  int _version = 0;
  bool _disposed = false;
  bool _used = false;
  String? _last;
  Duration? _lastAt;

  Future<void> describe(String text, String locale, Duration validUntil) async {
    if (_disposed || now() >= validUntil) return;
    final key = '$locale:$text';
    if (_last == key &&
        _lastAt != null &&
        now() - _lastAt! < const Duration(seconds: 6)) {
      return;
    }
    _last = key;
    _lastAt = now();
    final version = ++_version;
    _used = true;
    try {
      await port.stop().timeout(const Duration(milliseconds: 500));
      if (_disposed || version != _version || now() >= validUntil) return;
      await port.speak(text, locale);
      if (!_disposed && version == _version) onFailure(false);
    } on Object {
      if (!_disposed && version == _version) onFailure(true);
    }
  }

  Future<void> clear() async {
    ++_version;
    _last = null;
    _lastAt = null;
    if (!_used) return;
    try {
      await port.stop().timeout(const Duration(milliseconds: 500));
    } on Object {
      if (!_disposed) onFailure(true);
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await clear();
  }
}

import '../../presentation/controllers/tactile_description_speech.dart';

abstract interface class SpeechOutput {
  Future<void> initialize();
  Future<void> stop();
  Future<void> speak(String text);
}

class MobileSpeechOutput implements SpeechOutput {
  MobileSpeechOutput({TactileDescriptionSpeechPort? port})
    : _port = port ?? const NativeTactileDescriptionSpeech();
  final TactileDescriptionSpeechPort _port;
  String languageTag = 'id-ID';
  void Function()? onError;
  @override
  Future<void> initialize() async {
    // Timetable initializes native TTS in MainActivity; speak checks availability.
  }

  @override
  Future<void> stop() async {
    await _port.stop();
  }

  @override
  Future<void> speak(String text) async {
    await _port.speak(text, languageTag);
  }
}

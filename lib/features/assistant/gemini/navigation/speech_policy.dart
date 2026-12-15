import 'decision_reducer.dart';
import 'navigation_result.dart';

class SpeechAction {
  const SpeechAction(this.decision, this.interrupt);
  final AcceptedDecision decision;
  final bool interrupt;
}

class SpeechPolicy {
  int _lastNormalMs = -3000;
  int? _spokenVersion;
  bool _stopEpisode = false;
  AcceptedDecision? _pending;

  SpeechAction? offer(AcceptedDecision decision, int nowMs) {
    if (!decision.movement) {
      _pending = null;
      if (_stopEpisode && decision.command != Command.awaitingChoice) {
        return null;
      }
      if (_spokenVersion == decision.version) return null;
      _stopEpisode = true;
      _spokenVersion = decision.version;
      return SpeechAction(decision, true);
    }
    if (nowMs >= decision.validUntil) {
      _pending = null;
      return null;
    }
    if (_spokenVersion == decision.version) return null;
    _pending = decision;
    return flush(decision, nowMs);
  }

  SpeechAction? flush(AcceptedDecision current, int nowMs) {
    final pending = _pending;
    if (pending == null) return null;
    if (pending.version != current.version ||
        !current.movement ||
        nowMs >= current.validUntil) {
      _pending = null;
      return null;
    }
    if (nowMs - _lastNormalMs < 3000) return null;
    _pending = null;
    _spokenVersion = current.version;
    _stopEpisode = false;
    _lastNormalMs = nowMs;
    return SpeechAction(current, false);
  }

  SpeechAction repeat(AcceptedDecision current, int nowMs) {
    if (current.movement && nowMs >= current.validUntil) {
      return const SpeechAction(
        AcceptedDecision(
          version: -1,
          command: Command.stop,
          reason: 'stale',
          text: 'Berhenti. Panduan belum tersedia.',
          validUntil: 0,
        ),
        true,
      );
    }
    return SpeechAction(current, true);
  }
}

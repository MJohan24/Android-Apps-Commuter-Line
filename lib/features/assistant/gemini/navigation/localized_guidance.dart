import '../../../../l10n/app_localizations.dart';
import 'navigation_result.dart';

/// Translate validated semantics, not untrusted/free-form model text.
String localizedGuidance(
  AppLocalizations? copy,
  Command command,
  int? clock,
  String reason,
  String canonicalText,
) {
  if (copy == null) return canonicalText;
  return switch (command) {
    Command.forward => copy.geminiForward,
    Command.turnLeft || Command.turnRight => copy.geminiTurn('$clock'),
    Command.adjust => copy.geminiAdjust('$clock'),
    Command.awaitingChoice => copy.geminiJunction,
    Command.stop => switch (reason) {
      'obstacle' => copy.geminiSpeechObstacle,
      'hazard' => copy.geminiSpeechHazard,
      'warning_tactile' => copy.geminiSpeechWarning,
      'path_end' => copy.geminiSpeechEnd,
      'path_lost' => copy.geminiSpeechLost,
      _ => copy.geminiSpeechUnclear,
    },
  };
}

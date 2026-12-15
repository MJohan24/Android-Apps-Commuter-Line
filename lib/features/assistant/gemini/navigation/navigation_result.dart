enum Command {
  forward('forward'),
  adjust('adjust'),
  turnLeft('turn_left'),
  turnRight('turn_right'),
  stop('stop'),
  awaitingChoice('awaiting_choice');

  const Command(this.wire);
  final String wire;
  bool get movement => this != stop && this != awaitingChoice;
}

const states = {
  'following',
  'turning',
  'junction',
  'blocked',
  'path_end',
  'uncertain',
};
const reasons = {
  'path_straight',
  'path_adjustment',
  'path_turn',
  'junction',
  'obstacle',
  'hazard',
  'warning_tactile',
  'path_end',
  'path_lost',
  'poor_visibility',
  'camera_alignment',
  'uncertain',
};

Map<String, dynamic> strictObject(Object? value, Set<String> keys) {
  if (value is! Map<String, dynamic> ||
      value.keys.toSet().difference(keys).isNotEmpty ||
      keys.difference(value.keys.toSet()).isNotEmpty) {
    throw const FormatException('Object fields do not match contract.');
  }
  return value;
}

String enumString(Object? value, Set<String> choices) {
  if (value is! String || !choices.contains(value)) {
    throw const FormatException('Invalid enum.');
  }
  return value;
}

class NavigationResult {
  NavigationResult._(
    this.json,
    this.frameId,
    this.state,
    this.command,
    this.clock,
    this.lockAction,
    this.reason,
    this.branches,
    this.text,
  );
  final Map<String, dynamic> json;
  final int frameId;
  final String state;
  final Command command;
  final int? clock;
  final String lockAction;
  final String reason;
  final List<int> branches;
  final String text;
  bool get movement => command.movement;
  String get identity => '${command.wire}:$clock:$reason:${branches.join(',')}';

  static NavigationResult parse(Object? value) {
    final root = strictObject(value, {
      'schema_version',
      'frame_id',
      'state',
      'decision',
      'perception',
      'branches',
      'requires_user_choice',
      'speech',
    });
    if (root['schema_version'] != '1.0' ||
        root['frame_id'] is! int ||
        (root['frame_id'] as int) < 0) {
      throw const FormatException('Invalid version or frame ID.');
    }
    final state = enumString(root['state'], states);
    final decision = strictObject(root['decision'], {
      'command',
      'clock_direction',
      'lock_action',
      'reason',
    });
    final command = Command.values.firstWhere(
      (c) => c.wire == decision['command'],
      orElse: () => throw const FormatException('Invalid command.'),
    );
    final angle = decision['clock_direction'];
    if (angle != null && (angle is! int || angle < 1 || angle > 12)) {
      throw const FormatException('Invalid clock.');
    }
    final clock = angle as int?;
    final lock = enumString(decision['lock_action'], {
      'keep',
      'change',
      'release',
    });
    final reason = enumString(decision['reason'], reasons);
    final perception = strictObject(root['perception'], {
      'tactile_status',
      'obstacle_status',
      'hazard_status',
      'distance_meters',
    });
    final tactile = enumString(perception['tactile_status'], {
      'guiding',
      'warning',
      'absent',
      'uncertain',
    });
    final obstacle = enumString(perception['obstacle_status'], {
      'observed',
      'not_observed',
      'uncertain',
    });
    final hazard = enumString(perception['hazard_status'], {
      'observed',
      'not_observed',
      'uncertain',
    });
    if (perception['distance_meters'] != null) {
      throw const FormatException('Meters unsupported.');
    }
    if (root['branches'] is! List || root['requires_user_choice'] is! bool) {
      throw const FormatException('Invalid branches.');
    }
    final branches = <int>[];
    for (final branch in root['branches'] as List<dynamic>) {
      final item = strictObject(branch, {'clock_direction'});
      final v = item['clock_direction'];
      if (v is! int || v < 1 || v > 12 || v == 6 || branches.contains(v)) {
        throw const FormatException('Invalid branch.');
      }
      branches.add(v);
    }
    branches.sort();
    final speech = strictObject(root['speech'], {
      'requested',
      'priority',
      'event_key',
      'text',
    });
    if (speech['requested'] is! bool ||
        speech['event_key'] is! String ||
        speech['text'] is! String) {
      throw const FormatException('Invalid speech types.');
    }
    final priority = enumString(speech['priority'], {'normal', 'urgent'});
    final text = speech['text'] as String;
    if (text.length > 160) throw const FormatException('Speech too long.');
    if (command.movement) {
      if (tactile != 'guiding' ||
          obstacle != 'not_observed' ||
          hazard != 'not_observed' ||
          branches.isNotEmpty ||
          root['requires_user_choice'] != false ||
          priority != 'normal' ||
          lock == 'release') {
        throw const FormatException('Contradictory movement.');
      }
      final valid = switch (command) {
        Command.forward =>
          state == 'following' && clock == 12 && reason == 'path_straight',
        Command.adjust =>
          state == 'following' &&
              (clock == 1 || clock == 11) &&
              reason == 'path_adjustment',
        Command.turnLeft =>
          state == 'turning' &&
              clock != null &&
              clock >= 7 &&
              clock <= 11 &&
              reason == 'path_turn',
        Command.turnRight =>
          state == 'turning' &&
              clock != null &&
              clock >= 1 &&
              clock <= 5 &&
              reason == 'path_turn',
        _ => false,
      };
      if (!valid) {
        throw const FormatException('Command/state/direction mismatch.');
      }
      // Gemini chooses the command and generates its wording; only approved
      // command-specific wording can reach TTS.
      final expected = switch (command) {
        Command.forward => 'Maju.',
        Command.adjust => 'Sedikit ke arah jam $clock.',
        _ => 'Belok ke arah jam $clock.',
      };
      if (text != expected) {
        throw const FormatException('Speech does not match command.');
      }
    } else {
      if (clock != null || priority != 'urgent') {
        throw const FormatException('Invalid STOP direction/priority.');
      }
      if (command == Command.awaitingChoice) {
        if (state != 'junction' ||
            reason != 'junction' ||
            branches.length < 2 ||
            root['requires_user_choice'] != true) {
          throw const FormatException('Incomplete junction.');
        }
      } else if (!{'blocked', 'path_end', 'uncertain'}.contains(state) ||
          branches.isNotEmpty ||
          root['requires_user_choice'] != false) {
        throw const FormatException('Invalid STOP state.');
      }
      if (!text.startsWith('Berhenti.') ||
          RegExp(
            r'\b(aman|meter|maju|belok)\b',
            caseSensitive: false,
          ).hasMatch(text)) {
        throw const FormatException('Invalid STOP speech.');
      }
    }
    return NavigationResult._(
      root,
      root['frame_id'] as int,
      state,
      command,
      clock,
      lock,
      reason,
      List.unmodifiable(branches),
      text,
    );
  }
}

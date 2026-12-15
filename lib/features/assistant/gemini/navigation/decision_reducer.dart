import 'navigation_result.dart';

class AcceptedDecision {
  const AcceptedDecision({
    required this.version,
    required this.command,
    required this.reason,
    required this.text,
    required this.validUntil,
    this.clock,
    this.branches = const [],
  });
  final int version;
  final Command command;
  final int? clock;
  final String reason;
  final String text;
  final int validUntil;
  final List<int> branches;
  bool get movement => command.movement;
  String get identity => '${command.wire}:$clock:$reason:${branches.join(',')}';
  Map<String, dynamic> get context => {
    'command': command.wire,
    'clock_direction': clock,
    'reason': reason,
  };
}

class DecisionReducer {
  static const ttlMs = 1500;
  int _version = 0;
  int _lastId = -1;
  int _lastCapture = -1;
  int _count = 0;
  String? _candidate;
  List<int> _junction = [];
  int? selectedBranch;
  AcceptedDecision current = const AcceptedDecision(
    version: 0,
    command: Command.stop,
    reason: 'initializing',
    text: 'Berhenti. Panduan belum tersedia.',
    validUntil: 0,
  );
  Map<String, dynamic> get context => {
    'accepted': current.context,
    'candidate': _candidate,
    'candidate_count': _count,
    'selected_branch': selectedBranch,
    'junction_clocks': _junction,
  };

  AcceptedDecision forceStop(String reason) {
    _candidate = null;
    _count = 0;
    final changed =
        current.movement || current.command == Command.awaitingChoice;
    current = AcceptedDecision(
      version: changed ? ++_version : _version,
      command: Command.stop,
      reason: reason,
      text: 'Berhenti. Panduan belum tersedia.',
      validUntil: 0,
      branches: List.unmodifiable(_junction),
    );
    return current;
  }

  bool expire(int nowMs) {
    if (current.movement && nowMs >= current.validUntil) {
      forceStop('stale');
      return true;
    }
    return false;
  }

  void chooseBranch(int clock) {
    if (!_junction.contains(clock)) {
      throw ArgumentError('Cabang tidak tersedia.');
    }
    selectedBranch = clock;
    _candidate = null;
    _count = 0;
  }

  AcceptedDecision accept(
    NavigationResult result, {
    required int captureMs,
    required int nowMs,
  }) {
    if (nowMs < captureMs ||
        nowMs - captureMs >= ttlMs ||
        result.frameId <= _lastId ||
        captureMs < _lastCapture) {
      throw const FormatException('Stale or out-of-order observation.');
    }
    if (_lastCapture >= 0 && captureMs - _lastCapture >= ttlMs) {
      forceStop('observation_gap');
    }
    _lastId = result.frameId;
    _lastCapture = captureMs;
    if (result.lockAction == 'keep' &&
        result.movement &&
        '${result.command.wire}:${result.clock}' !=
            '${current.command.wire}:${current.clock}' &&
        result.identity != _candidate) {
      throw const FormatException('Keep cannot change lock.');
    }
    if (result.command == Command.awaitingChoice) {
      final changedBranches = _junction.join(',') != result.branches.join(',');
      _junction = result.branches;
      if (changedBranches || !_junction.contains(selectedBranch)) {
        selectedBranch = null;
      }
      _candidate = null;
      _count = 0;
      return _set(result, captureMs);
    }
    if (!result.movement) {
      _candidate = null;
      _count = 0;
      return _set(result, captureMs);
    }
    if (_junction.isNotEmpty &&
        (selectedBranch == null || result.clock != selectedBranch)) {
      if (current.command != Command.awaitingChoice) {
        forceStop('junction_choice_pending');
      }
      return current;
    }
    if (current.movement && current.identity == result.identity) {
      return _set(result, captureMs);
    }
    if (_candidate != result.identity) {
      forceStop('confirming_direction');
      _candidate = result.identity;
      _count = 1;
    } else {
      _count++;
    }
    if (_count < 3) return current;
    _junction = [];
    selectedBranch = null;
    _candidate = null;
    _count = 0;
    return _set(result, captureMs);
  }

  AcceptedDecision _set(NavigationResult r, int captureMs) {
    final changed = current.identity != r.identity;
    current = AcceptedDecision(
      version: changed ? ++_version : _version,
      command: r.command,
      reason: r.reason,
      clock: r.clock,
      branches: r.branches,
      text: r.text,
      validUntil: captureMs + ttlMs,
    );
    return current;
  }
}

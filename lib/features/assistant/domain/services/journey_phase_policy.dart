import '../models/journey_guidance_context.dart';

/// Deterministic progress. GPS suggestions never call a transition themselves.
class JourneyPhasePolicy {
  JourneyPhasePolicy(this.context);
  final JourneyGuidanceContext context;

  bool confirmAtStation(String stationId) {
    if (context.terminal ||
        context.phase != JourneyPhase.approaching ||
        stationId != context.currentLeg.from.id) {
      return false;
    }
    context.confirmedStationId = stationId;
    context.indoor = null;
    context.phase = JourneyPhase.atStation;
    return true;
  }

  bool matchIndoor(IndoorLocationEvidence evidence, Duration now) {
    context.indoor = null;
    if (context.terminal ||
        (context.phase != JourneyPhase.atStation &&
            context.phase != JourneyPhase.atDestination) ||
        evidence.stationId != context.expectedStation.id ||
        !evidence.validAt(now)) {
      return false;
    }
    context.indoor = evidence;
    return true;
  }

  /// Records the user's report of having boarded; never instructs boarding.
  bool confirmBoarded() {
    if (context.phase != JourneyPhase.atStation) return false;
    context.indoor = null;
    context.confirmedStationId = null;
    context.phase = JourneyPhase.onTrain;
    return true;
  }

  bool confirmAlighted(String stationId) {
    if (context.phase != JourneyPhase.onTrain ||
        stationId != context.currentLeg.to.id) {
      return false;
    }
    context.indoor = null;
    context.confirmedStationId = stationId;
    if (context.legIndex + 1 < context.legs.length) {
      context.legIndex++;
      // Walking transfers can have a different next boarding station.
      context.confirmedStationId = null;
      context.phase = JourneyPhase.approaching;
    } else {
      context.phase = JourneyPhase.atDestination;
    }
    return true;
  }

  bool selectExit(VerifiedStationExit exit, Duration now) {
    if (context.phase != JourneyPhase.atDestination ||
        exit.stationId != context.destination.id ||
        exit.id.trim().isEmpty ||
        exit.mapVersion.trim().isEmpty ||
        now >= exit.validUntil) {
      return false;
    }
    context.selectedExit = exit;
    return true;
  }

  bool confirmExited(Duration now) {
    final anchor = context.indoor;
    final exit = context.selectedExit;
    if (context.phase != JourneyPhase.atDestination ||
        anchor == null ||
        exit == null ||
        !anchor.validAt(now) ||
        now >= exit.validUntil ||
        anchor.exitId != exit.id ||
        anchor.mapVersion != exit.mapVersion ||
        anchor.stationId != exit.stationId) {
      return false;
    }
    context.phase = JourneyPhase.completed;
    context.indoor = null;
    return true;
  }

  bool indoorValid(Duration now) {
    final evidence = context.indoor;
    return !context.terminal &&
        (context.phase == JourneyPhase.atStation ||
            context.phase == JourneyPhase.atDestination) &&
        evidence != null &&
        evidence.stationId == context.expectedStation.id &&
        evidence.validAt(now);
  }

  void invalidateLocation() => context.indoor = null;

  void cancel() {
    context.indoor = null;
    context.selectedExit = null;
    context.phase = JourneyPhase.cancelled;
  }
}

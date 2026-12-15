enum JourneyPhase {
  approaching,
  atStation,
  onTrain,
  atDestination,
  completed,
  cancelled,
}

class JourneyStation {
  const JourneyStation({required this.id, required this.name});
  final String id;
  final String name;
}

class JourneyRailLeg {
  const JourneyRailLeg({
    required this.from,
    required this.to,
    required this.lineName,
  });
  final JourneyStation from;
  final JourneyStation to;
  final String lineName;
}

/// Resolved by an approved marker/map provider, never by a confirmation button.
class IndoorLocationEvidence {
  const IndoorLocationEvidence({
    required this.stationId,
    required this.anchorId,
    required this.floor,
    required this.mapVersion,
    required this.capturedAt,
    required this.validUntil,
    required this.headingDegrees,
    required this.sourceVerified,
    this.exitId,
  });
  final String stationId;
  final String anchorId;
  final String floor;
  final String mapVersion;
  final Duration capturedAt;
  final Duration validUntil;
  final double headingDegrees;
  final bool sourceVerified;
  final String? exitId;

  bool validAt(Duration now) =>
      sourceVerified &&
      anchorId.trim().isNotEmpty &&
      floor.trim().isNotEmpty &&
      mapVersion.trim().isNotEmpty &&
      capturedAt <= now &&
      now < validUntil &&
      headingDegrees.isFinite &&
      headingDegrees >= 0 &&
      headingDegrees < 360;
}

class VerifiedStationExit {
  const VerifiedStationExit({
    required this.id,
    required this.stationId,
    required this.mapVersion,
    required this.validUntil,
  });
  final String id;
  final String stationId;
  final String mapVersion;
  final Duration validUntil;
}

/// Session progress and localization are deliberately independent.
class JourneyGuidanceContext {
  JourneyGuidanceContext({required List<JourneyRailLeg> legs})
    : legs = List.unmodifiable(legs) {
    if (legs.isEmpty ||
        legs.any(
          (leg) =>
              leg.from.id.trim().isEmpty ||
              leg.to.id.trim().isEmpty ||
              leg.from.name.trim().isEmpty ||
              leg.to.name.trim().isEmpty,
        )) {
      throw ArgumentError('A journey needs identified rail legs');
    }
  }
  final List<JourneyRailLeg> legs;
  JourneyPhase phase = JourneyPhase.approaching;
  int legIndex = 0;
  IndoorLocationEvidence? indoor;
  VerifiedStationExit? selectedExit;
  String? confirmedStationId;

  JourneyRailLeg get currentLeg => legs[legIndex];
  JourneyStation get origin => legs.first.from;
  JourneyStation get destination => legs.last.to;
  JourneyStation get expectedStation => switch (phase) {
    JourneyPhase.approaching || JourneyPhase.atStation => currentLeg.from,
    _ => currentLeg.to,
  };
  bool get terminal =>
      phase == JourneyPhase.completed || phase == JourneyPhase.cancelled;
}

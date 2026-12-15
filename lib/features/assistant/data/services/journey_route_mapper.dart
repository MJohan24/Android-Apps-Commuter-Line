import '../../../route_result/domain/entities/route_plan.dart';
import '../../domain/models/journey_guidance_context.dart';

/// Rail legs are taken from the selected API itinerary, never guessed from GPS.
JourneyGuidanceContext? journeyContextFromRoute(RoutePlan route) {
  final stations = route.stationSequence;
  if (stations.length < 2) return null;
  if (route.railLegs.isNotEmpty) {
    final typed = route.railLegs;
    if (typed.length != route.transferCount + 1 ||
        typed.first.fromStationId != stations.first.stationId ||
        typed.last.toStationId != stations.last.stationId ||
        typed.any(
          (leg) =>
              leg.fromStationId == leg.toStationId ||
              leg.fromStationId.trim().isEmpty ||
              leg.toStationId.trim().isEmpty ||
              leg.fromStationName.trim().isEmpty ||
              leg.toStationName.trim().isEmpty ||
              leg.lineId.trim().isEmpty ||
              leg.lineName.trim().isEmpty,
        )) {
      return null;
    }
    return JourneyGuidanceContext(
      legs: typed
          .map(
            (leg) => JourneyRailLeg(
              from: JourneyStation(
                id: leg.fromStationId,
                name: leg.fromStationName,
              ),
              to: JourneyStation(id: leg.toStationId, name: leg.toStationName),
              lineName: leg.lineName,
            ),
          )
          .toList(),
    );
  }
  // Older APIs deduplicate transfer nodes. Only unambiguous direct routes can
  // be mapped without the explicit railLegs contract.
  if (route.hasTransit ||
      route.transferCount != 0 ||
      stations.any((s) => s.line.id != stations.first.line.id)) {
    return null;
  }
  if (stations.any(
    (s) =>
        s.stationId.trim().isEmpty ||
        s.name.trim().isEmpty ||
        s.line.id.trim().isEmpty ||
        s.line.name.trim().isEmpty,
  )) {
    return null;
  }
  final legs = <JourneyRailLeg>[];
  var start = 0;
  for (var i = 1; i <= stations.length; i++) {
    if (i < stations.length && stations[i].line.id == stations[start].line.id) {
      continue;
    }
    final first = stations[start];
    final last = stations[i - 1];
    if (first.stationId != last.stationId) {
      legs.add(
        JourneyRailLeg(
          from: JourneyStation(id: first.stationId, name: first.name),
          to: JourneyStation(id: last.stationId, name: last.name),
          lineName: first.line.name,
        ),
      );
    } else {
      // A one-node leg has insufficient boarding/alighting information.
      return null;
    }
    start = i;
  }
  if (legs.isEmpty) return null;
  return JourneyGuidanceContext(legs: legs);
}

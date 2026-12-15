import 'package:flutter/foundation.dart';
import '../../../home/data/services/user_location_service.dart';
import '../../../home/data/krl_station_locations.dart';
import '../../../home/presentation/controllers/station_location_tracker.dart';
import '../../../home/domain/services/nearest_krl_station.dart';
import '../../domain/models/journey_guidance_context.dart';
import '../../domain/services/journey_phase_policy.dart';

class JourneyGuidanceController extends ChangeNotifier {
  JourneyGuidanceController({
    required JourneyGuidanceContext context,
    StationLocationTracker? tracker,
  }) : policy = JourneyPhasePolicy(context),
       tracker =
           tracker ??
           StationLocationTracker(
             service: const UserLocationService(),
             stations: krlStationLocations,
           ) {
    this.tracker.addListener(_changed);
  }
  final JourneyPhasePolicy policy;
  final StationLocationTracker tracker;
  bool _disposed = false;
  JourneyGuidanceContext get context => policy.context;
  NearestKrlStationResult? get nearby => tracker.nearby;

  Future<void> locate() => tracker.start(requestPermission: true);

  bool confirmStation() {
    final changed = policy.confirmAtStation(context.currentLeg.from.id);
    if (changed) {
      tracker.stop();
      _changed();
    }
    return changed;
  }

  bool confirmBoarded() {
    final changed = policy.confirmBoarded();
    if (changed) {
      tracker.stop();
      _changed();
    }
    return changed;
  }

  bool confirmAlighted() {
    final changed = policy.confirmAlighted(context.currentLeg.to.id);
    if (changed) _changed();
    return changed;
  }

  void pause() {
    tracker.stop();
    policy.invalidateLocation();
    _changed();
  }

  void cancel() {
    policy.cancel();
    tracker.stop();
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    tracker.removeListener(_changed);
    tracker.dispose();
    super.dispose();
  }
}

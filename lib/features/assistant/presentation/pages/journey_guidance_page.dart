import 'package:flutter/material.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../route_result/domain/entities/route_plan.dart';
import '../../data/services/journey_route_mapper.dart';
import '../../domain/models/journey_guidance_context.dart';
import '../controllers/journey_guidance_controller.dart';

class JourneyGuidancePage extends StatefulWidget {
  const JourneyGuidancePage({super.key, this.route, this.controller});
  final RoutePlan? route;
  final JourneyGuidanceController? controller;
  @override
  State<JourneyGuidancePage> createState() => _JourneyGuidancePageState();
}

class _JourneyGuidancePageState extends State<JourneyGuidancePage>
    with WidgetsBindingObserver {
  JourneyGuidanceController? _controller;
  bool get _ownsController => widget.controller == null;

  @override
  void initState() {
    super.initState();
    final context = widget.route == null
        ? null
        : journeyContextFromRoute(widget.route!);
    _controller =
        widget.controller ??
        (context == null ? null : JourneyGuidanceController(context: context));
    _controller?.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _controller?.pause();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.removeListener(_changed);
    _controller?.pause();
    if (_ownsController) _controller?.dispose();
    super.dispose();
  }

  Future<void> _confirm(VoidCallback action) async {
    final l10n = AppLocalizations.of(context)!;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.journeyGuideConfirmation),
        content: Text(l10n.journeyGuideConfirmQuestion),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.journeyGuideCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.journeyGuideConfirm),
          ),
        ],
      ),
    );
    if (mounted && accepted == true) action();
  }

  String _phaseLabel(JourneyPhase phase, AppLocalizations l10n) =>
      switch (phase) {
        JourneyPhase.approaching => l10n.journeyGuideApproaching,
        JourneyPhase.atStation => l10n.journeyGuideStation,
        JourneyPhase.onTrain => l10n.journeyGuideTrain,
        JourneyPhase.atDestination => l10n.journeyGuideExit,
        JourneyPhase.completed => l10n.journeyGuideCompleted,
        JourneyPhase.cancelled => l10n.journeyGuideCancelled,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.journeyGuideTitle)),
      body: controller == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(l10n.journeyGuideUnavailable),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  '${controller.context.origin.name} → ${controller.context.destination.name}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                Text(l10n.journeyGuideScope),
                const SizedBox(height: 16),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _phaseLabel(controller.context.phase, l10n),
                    key: const Key('journey-phase'),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                const SizedBox(height: 12),
                Text(l10n.journeyGuideManual),
                const SizedBox(height: 16),
                if (controller.context.phase == JourneyPhase.approaching) ...[
                  Text(l10n.journeyGuideGpsNote),
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      controller.nearby == null
                          ? l10n.journeyGuideGpsUnknown
                          : l10n.journeyGuideGpsNearby(
                              controller.nearby!.station.name,
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const Key('journey-locate'),
                    onPressed: controller.tracker.loading
                        ? null
                        : controller.locate,
                    icon: controller.tracker.loading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location),
                    label: Text(l10n.journeyGuideLocate),
                  ),
                  FilledButton(
                    key: const Key('journey-confirm-station'),
                    onPressed: () =>
                        _confirm(() => controller.confirmStation()),
                    child: Text(
                      l10n.journeyGuideAtStation(
                        controller.context.currentLeg.from.name,
                      ),
                    ),
                  ),
                ],
                if (controller.context.phase == JourneyPhase.atStation) ...[
                  Text(l10n.journeyGuideAnchorMissing),
                  const SizedBox(height: 12),
                  Text(controller.context.currentLeg.lineName),
                  FilledButton(
                    key: const Key('journey-confirm-boarded'),
                    onPressed: () =>
                        _confirm(() => controller.confirmBoarded()),
                    child: Text(l10n.journeyGuideBoarded),
                  ),
                ],
                if (controller.context.phase == JourneyPhase.onTrain) ...[
                  Text(controller.context.currentLeg.lineName),
                  FilledButton(
                    key: const Key('journey-confirm-alighted'),
                    onPressed: () =>
                        _confirm(() => controller.confirmAlighted()),
                    child: Text(
                      l10n.journeyGuideAlighted(
                        controller.context.currentLeg.to.name,
                      ),
                    ),
                  ),
                ],
                if (controller.context.phase == JourneyPhase.atDestination)
                  Text(l10n.journeyGuideExitMissing),
                if (!controller.context.terminal) ...[
                  const SizedBox(height: 24),
                  OutlinedButton.icon(
                    key: const Key('journey-stop'),
                    onPressed: controller.cancel,
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: Text(l10n.journeyGuideStop),
                  ),
                ],
              ],
            ),
    );
  }
}

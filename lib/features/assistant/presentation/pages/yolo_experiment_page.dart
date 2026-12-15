import 'dart:async';
import 'package:flutter/material.dart';
import '../../../../l10n/app_localizations.dart';
import '../controllers/yolo_experiment_controller.dart';
import '../controllers/tactile_description_speech.dart';
import '../../domain/services/tactile_direction_reader.dart';

class YoloExperimentPage extends StatefulWidget {
  const YoloExperimentPage({
    super.key,
    this.controller,
    this.autoStart = true,
    this.speechPort,
  });
  final YoloExperimentController? controller;
  final bool autoStart;
  final TactileDescriptionSpeechPort? speechPort;
  @override
  State<YoloExperimentPage> createState() => _YoloExperimentPageState();
}

class _YoloExperimentPageState extends State<YoloExperimentPage> {
  late final YoloExperimentController controller;
  late final TactileDescriptionSpeech speech;
  final _clock = Stopwatch()..start();
  bool audioEnabled = true, audioFailed = false;
  AppLocalizations? copy;
  String localeTag = 'id-ID';
  @override
  void initState() {
    super.initState();
    controller = widget.controller ?? YoloExperimentController();
    speech = TactileDescriptionSpeech(
      port: widget.speechPort ?? const NativeTactileDescriptionSpeech(),
      now: () => _clock.elapsed,
      onFailure: (failed) {
        if (mounted && audioFailed != failed) {
          setState(() => audioFailed = failed);
        }
      },
    );
    controller.addListener(_refresh);
    if (widget.autoStart) unawaited(controller.start());
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {});
    final l10n = copy;
    if (!audioEnabled ||
        !controller.running ||
        l10n == null ||
        (controller.status != YoloExperimentStatus.active &&
            controller.status != YoloExperimentStatus.stale)) {
      unawaited(speech.clear());
      return;
    }
    final remaining = controller.window.value == null
        ? const Duration(seconds: 2)
        : const Duration(seconds: 2) - controller.age;
    unawaited(
      speech.describe(
        _description(l10n),
        localeTag,
        _clock.elapsed + remaining,
      ),
    );
  }

  String _description(AppLocalizations l10n) => switch (controller.direction) {
    TactileDirection.straight => l10n.tactileDescriptionStraight,
    TactileDirection.left => l10n.tactileDescriptionLeft,
    TactileDirection.right => l10n.tactileDescriptionRight,
    TactileDirection.unreadable => l10n.tactileDescriptionUnreadable,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    copy = AppLocalizations.of(context);
    final language = Localizations.localeOf(context).languageCode;
    localeTag = switch (language) {
      'en' => 'en-US',
      'ar' => 'ar',
      'zh' => 'zh-CN',
      _ => 'id-ID',
    };
  }

  @override
  void dispose() {
    controller.removeListener(_refresh);
    unawaited(speech.dispose());
    if (widget.controller == null) {
      controller.dispose();
    } else {
      unawaited(controller.stop());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final observation = controller.window.value;
    final l10n = AppLocalizations.of(context)!;
    final status = switch (controller.status) {
      YoloExperimentStatus.idle => l10n.yoloExperimentIdle,
      YoloExperimentStatus.loading => l10n.yoloExperimentLoading,
      YoloExperimentStatus.waiting => l10n.yoloExperimentWaiting,
      YoloExperimentStatus.stale => l10n.yoloExperimentStale,
      YoloExperimentStatus.unavailable => l10n.yoloExperimentUnavailable,
      YoloExperimentStatus.unsupportedFormat => l10n.yoloExperimentFormat,
      YoloExperimentStatus.failed => l10n.yoloExperimentFailed,
      YoloExperimentStatus.stopped => l10n.yoloExperimentStopped,
      YoloExperimentStatus.active =>
        observation == null
            ? l10n.yoloExperimentStale
            : l10n.yoloExperimentCounts(
                observation.persons,
                observation.objects,
                observation.tactile,
                observation.processingMs,
              ),
    };
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: Text(l10n.yoloExperimentTitle)),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                l10n.yoloExperimentWarning,
                style: const TextStyle(
                  color: Colors.amber,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Expanded(
              child: observation == null
                  ? const Center(
                      child: Icon(
                        Icons.videocam_off,
                        color: Colors.white54,
                        size: 64,
                      ),
                    )
                  : Image.memory(
                      observation.png,
                      gaplessPlayback: false,
                      fit: BoxFit.contain,
                      semanticLabel: l10n.yoloExperimentFrame,
                    ),
            ),
            Flexible(
              flex: 0,
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _description(l10n),
                        style: const TextStyle(
                          color: Colors.yellow,
                          fontSize: 20,
                        ),
                      ),
                      SwitchListTile(
                        title: Text(
                          l10n.tactileDescriptionAudio,
                          style: const TextStyle(color: Colors.white),
                        ),
                        value: audioEnabled,
                        onChanged: (value) {
                          setState(() => audioEnabled = value);
                          _refresh();
                        },
                      ),
                      if (audioFailed)
                        Text(
                          l10n.tactileDescriptionAudioFailed,
                          style: const TextStyle(color: Colors.amber),
                        ),
                      Text(status, style: const TextStyle(color: Colors.white)),
                      if (observation != null)
                        Text(
                          l10n.yoloExperimentAge(controller.age.inMilliseconds),
                          style: const TextStyle(color: Colors.white70),
                        ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: controller.running
                            ? controller.stop
                            : controller.start,
                        icon: Icon(
                          controller.running ? Icons.stop : Icons.play_arrow,
                        ),
                        label: Text(
                          controller.running
                              ? l10n.yoloExperimentStop
                              : l10n.yoloExperimentStart,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

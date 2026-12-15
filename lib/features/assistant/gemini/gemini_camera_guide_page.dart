import 'dart:async';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'gemini_localizations.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/presentation/widgets/auth_scope.dart';
import 'gemini_guidance_card.dart';
import 'navigation/camera_frame_source.dart';
import 'navigation/navigation_controller.dart';
import 'navigation/development_config.dart' as development;
import '../presentation/models/camera_guide_copy.dart';

class NavigationScreen extends StatefulWidget {
  const NavigationScreen({
    super.key,
    this.controller,
    this.embeddedApiKey = development.developmentApiKey,
  });
  final NavigationController? controller;
  final String embeddedApiKey;
  @override
  State<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends State<NavigationScreen>
    with WidgetsBindingObserver {
  late final NavigationController navigation;
  final keyInput = TextEditingController();
  @override
  void initState() {
    super.initState();
    navigation = widget.controller ?? NavigationController();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final copy = geminiCopy(context);
    final existing = CameraGuideCopy.fromL10n(
      copy,
      Localizations.localeOf(context),
    );
    navigation.configureSpeech(copy, existing.languageTag);
    _syncReporterUser();
  }

  void _syncReporterUser() {
    final user = context
        .getInheritedWidgetOfExactType<AuthScope>()
        ?.notifier
        ?.user;
    navigation.reporter.setUser(
      id: user?.id,
      name: user?.name,
      phone: user?.phone,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached ||
        (state == AppLifecycleState.inactive && !navigation.starting)) {
      keyInput.clear();
      unawaited(navigation.stop());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    keyInput.dispose();
    if (widget.controller == null) navigation.dispose();
    super.dispose();
  }

  void start() {
    final key = development.sessionApiKey(keyInput.text, widget.embeddedApiKey);
    keyInput.clear();
    FocusScope.of(context).unfocus();
    _syncReporterUser();
    unawaited(navigation.start(key, diagnostic: true));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    appBar: AppBar(title: Text(geminiCopy(context).cameraGuideTitle)),
    body: SafeArea(
      child: AnimatedBuilder(
        animation: navigation,
        builder: (context, _) {
          final source = navigation.source;
          final camera = source is CameraFrameSource ? source.controller : null;
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.assistant_navigation,
                                color: AppColors.primaryPurple,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  geminiCopy(context).geminiHeading,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            geminiCopy(context).cameraGuideActiveMessage,
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (!navigation.active && !navigation.starting) ...[
                    if (widget.embeddedApiKey.isEmpty)
                      TextField(
                        controller: keyInput,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: geminiCopy(context).geminiKeyLabel,
                          prefixIcon: Icon(Icons.key_outlined),
                        ),
                      ),
                    FilledButton(
                      onPressed:
                          widget.embeddedApiKey.trim().isNotEmpty ||
                              keyInput.text.trim().isNotEmpty
                          ? start
                          : null,
                      child: Text(geminiCopy(context).geminiStart),
                    ),
                  ],
                  if (navigation.starting) const LinearProgressIndicator(),
                  if (camera != null && camera.value.isInitialized)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Builder(
                            builder: (_) {
                              final previewSize = camera.value.previewSize;
                              if (previewSize == null) {
                                return CameraPreview(camera);
                              }
                              final orientation =
                                  camera.value.previewPauseOrientation ??
                                  camera.value.lockedCaptureOrientation ??
                                  camera.value.deviceOrientation;
                              final isLandscape =
                                  orientation ==
                                      DeviceOrientation.landscapeLeft ||
                                  orientation ==
                                      DeviceOrientation.landscapeRight;
                              final longSide = math.max(
                                previewSize.width,
                                previewSize.height,
                              );
                              final shortSide = math.min(
                                previewSize.width,
                                previewSize.height,
                              );
                              return FittedBox(
                                fit: BoxFit.cover,
                                clipBehavior: Clip.hardEdge,
                                child: SizedBox(
                                  width: isLandscape ? longSide : shortSide,
                                  height: isLandscape ? shortSide : longSide,
                                  child: CameraPreview(camera),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  if (navigation.diagnosticMode)
                    GeminiGuidanceCard(
                      status: navigation.starting
                          ? geminiCopy(context).cameraGuideStateLoading
                          : navigation.active
                          ? navigation.status.toLowerCase().contains('berhenti')
                                ? geminiCopy(context).cameraGuideStateError
                                : geminiCopy(context).cameraGuideStateActive
                          : geminiCopy(context).cameraGuideStateStopped,
                      proposal:
                          !navigation.active ||
                              navigation.status.toLowerCase().contains(
                                'berhenti',
                              )
                          ? const {'command': 'stop'}
                          : navigation.modelProposal,
                      trace: navigation.requestTrace,
                    ),
                  if (navigation.canStop)
                    FilledButton.tonal(
                      onPressed: () {
                        keyInput.clear();
                        unawaited(navigation.stop());
                      },
                      child: Text(geminiCopy(context).geminiEnd),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

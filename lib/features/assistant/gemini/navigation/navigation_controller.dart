import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'camera_frame_source.dart';
import 'decision_reducer.dart';
import 'frame_encoder.dart';
import 'frame_scheduler.dart';
import 'frame_source.dart';
import 'gemini_navigation_client.dart';
import 'guidance_watchdog.dart';
import 'speech_output.dart';
import 'speech_policy.dart';
import 'session_metrics.dart';
import 'navigation_result.dart';
import '../../../../l10n/app_localizations.dart';
import 'localized_guidance.dart';
import '../../data/services/admin_camera_reporter.dart';

class NavigationController extends ChangeNotifier {
  NavigationController({
    SpeechOutput? speech,
    int Function()? nowMs,
    AdminCameraReporter? reporter,
    this.sourceFactory,
    this.apiFactory,
    this.encoder = encodeFrame,
  }) : reporter = reporter ?? AdminCameraReporter(),
       _ownsReporter = reporter == null,
       speech = speech ?? MobileSpeechOutput(),
       clock = nowMs ?? _monotonic {
    if (this.speech is MobileSpeechOutput) {
      (this.speech as MobileSpeechOutput).onError = _speechFailure;
    }
  }
  static final _watch = Stopwatch()..start();
  static int _monotonic() => _watch.elapsedMilliseconds;
  final AdminCameraReporter reporter;
  final bool _ownsReporter;
  final SpeechOutput speech;
  final int Function() clock;
  final FrameSource Function(int, int Function())? sourceFactory;
  final Future<NavigationApi> Function(String, int Function())? apiFactory;
  final Future<CameraFrame> Function(RawFrame) encoder;
  DecisionReducer reducer = DecisionReducer();
  SpeechPolicy policy = SpeechPolicy();
  FrameScheduler scheduler = FrameScheduler();
  GuidanceWatchdog watchdog = GuidanceWatchdog();
  FrameSource? source;
  NavigationApi? _api;
  StreamSubscription<RawFrame>? _subscription;
  Timer? _timer;
  int _session = 0;
  int _speechEpoch = 0;
  bool active = false;
  bool starting = false;
  bool get canStop => active || starting || reporter.hasSession;
  bool _disposed = false;
  bool _diagnostic = false;
  bool get diagnosticMode => _diagnostic;
  int get requestTimeoutMs => _diagnostic ? 30000 : 3000;
  Map<String, Object?> requestTrace = {};
  Map<String, Object?>? modelProposal;
  int? encodingMs;
  int? _traceStartedMs;
  String? _developmentSpeechIdentity;
  int? _developmentSpeechMs;
  AppLocalizations? _speechCopy;
  String? _languageTag;
  void configureSpeech(AppLocalizations copy, String languageTag) {
    if (_languageTag == languageTag) return;
    _speechCopy = copy;
    _languageTag = languageTag;
    ++_speechEpoch;
    _developmentSpeechIdentity = null;
    _developmentSpeechMs = null;
    if (speech is MobileSpeechOutput) {
      (speech as MobileSpeechOutput).languageTag = languageTag;
    }
    if (active || starting) {
      unawaited(speech.stop().catchError((Object _) => _speechFailure()));
    }
  }

  String status = 'Tidak aktif';
  int responses = 0;
  int rejected = 0;
  int? lastLatencyMs;
  final List<int> latencies = [];
  Map<String, dynamic> usage = {};
  SessionMetrics metrics = SessionMetrics(0);
  Map<String, dynamic> get diagnostics => {
    ...metrics.snapshot(
      clock(),
      captured: scheduler.offered,
      selected: scheduler.selected,
      skipped: scheduler.skipped,
    ),
    'mode': _diagnostic ? 'diagnostic_only' : 'navigation',
    'request_timeout_ms': requestTimeoutMs,
    'encoding_ms': encodingMs,
    'request': {
      ...requestTrace,
      if (_traceStartedMs != null &&
          requestTrace['phase'] != 'complete' &&
          requestTrace['phase'] != 'failed')
        'request_elapsed_ms': clock() - _traceStartedMs!,
    },
    'model_proposal_not_guidance': modelProposal,
  };
  AcceptedDecision get decision => reducer.current;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<NavigationApi> _createApi(String key) async {
    if (apiFactory != null) return apiFactory!(key, clock);
    final prompt = await rootBundle.loadString(
      'assets/gemini/navigation.prompt.txt',
    );
    final schema =
        jsonDecode(
              await rootBundle.loadString(
                'assets/gemini/navigation.schema.json',
              ),
            )
            as Map<String, dynamic>;
    final session = _session;
    return GeminiNavigationClient(
      apiKey: key,
      prompt: prompt,
      schema: schema,
      nowMs: clock,
      timeout: Duration(milliseconds: requestTimeoutMs),
      onTrace: (trace) {
        if (session != _session || _disposed) return;
        requestTrace = Map.unmodifiable(trace);
        if (trace['phase'] == 'sending') _traceStartedMs = clock();
        _notify();
      },
    );
  }

  Future<void> start(String key, {bool diagnostic = false}) async {
    if (active || starting || _disposed || key.trim().isEmpty) return;
    final session = ++_session;
    _diagnostic = diagnostic;
    requestTrace = {};
    modelProposal = null;
    encodingMs = null;
    _traceStartedMs = null;
    _developmentSpeechIdentity = null;
    _developmentSpeechMs = null;
    starting = true;
    status = 'Menyiapkan kamera dan suara';
    reducer = DecisionReducer();
    policy = SpeechPolicy();
    scheduler = FrameScheduler();
    watchdog = GuidanceWatchdog();
    responses = 0;
    rejected = 0;
    latencies.clear();
    usage = {};
    metrics = SessionMetrics(clock());
    lastLatencyMs = null;
    _notify();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (starting) {
        _notify();
      } else {
        tick();
      }
    });
    FrameSource? createdSource;
    NavigationApi? createdApi;
    reporter.startSession();
    try {
      await speech.initialize();
      createdApi = await _createApi(key.trim());
      if (session != _session) {
        createdApi.dispose();
        return;
      }
      _api = createdApi;
      if (createdApi is GeminiNavigationClient) await createdApi.verifyAccess();
      if (session != _session) {
        createdApi.dispose();
        return;
      }
      createdSource =
          sourceFactory?.call(session, clock) ??
          CameraFrameSource(session, clock);
      source = createdSource;
      _api = createdApi;
      _subscription = createdSource.frames.listen(
        (frame) {
          if (session != _session || frame.sessionId != session) return;
          watchdog.lastCameraMs = frame.capturedMs;
          scheduler.offer(frame);
        },
        onError: (Object _) {
          if (session == _session) {
            unawaited(_shutdown('Kamera gagal. Sesi dihentikan.'));
          }
        },
      );
      await createdSource.start();
      if (session != _session) {
        await createdSource.stop();
        return;
      }
      starting = false;
      active = true;
      status = 'Aktif — prototype';
      _emit(policy.offer(decision, clock()));
      _notify();
    } catch (error) {
      if (session != _session) return;
      if (error is NavigationApiFailure) {
        reporter.analysisFailed(
          error.kind == ApiFailureKind.timeout
              ? 'NETWORK_TIMEOUT'
              : 'VISION_PROVIDER_UNAVAILABLE',
        );
      } else {
        reporter.cameraInitFailed();
      }
      await _halt();
      if (session + 1 != _session || _disposed) return;
      status = 'Gagal memulai. Periksa izin kamera, suara, dan API.';
      _notify();
    }
  }

  void tick() {
    if (!active) return;
    final now = clock();
    final failure = watchdog.failure(now);
    if (failure != null) _stopDecision(failure);
    if (reducer.expire(now)) _emit(policy.offer(decision, now));
    _emit(policy.flush(decision, now));
    scheduler.intervalMs = _diagnostic
        ? 1500
        : (decision.command == Command.forward ? 1000 : 500);
    final frame = scheduler.take(now);
    if (frame != null && failure == null) {
      unawaited(_analyze(frame, _session, scheduler, _api!));
    } else if (frame != null) {
      scheduler.complete();
    }
    _notify();
  }

  Future<void> _analyze(
    RawFrame raw,
    int session,
    FrameScheduler queue,
    NavigationApi api,
  ) async {
    try {
      final encodeStarted = clock();
      final frame = await encoder(raw);
      if (session != _session) return;
      encodingMs = clock() - encodeStarted;
      if (!_diagnostic && clock() - frame.capturedMs > 400) {
        throw const FormatException('Encoding stale');
      }
      final envelope = await api.analyze(frame, reducer.context);
      if (session != _session || !active) return;
      if (envelope.frame.sessionId != session ||
          envelope.frame.id != raw.id ||
          envelope.frame.capturedMs != raw.capturedMs) {
        throw const FormatException('Session mismatch');
      }
      if (!_diagnostic) {
        reducer.accept(
          envelope.result,
          captureMs: raw.capturedMs,
          nowMs: clock(),
        );
      }
      responses++;
      lastLatencyMs = clock() - raw.capturedMs;
      if (_diagnostic) {
        modelProposal = {
          'command': envelope.result.command.name,
          'clock_direction': envelope.result.clock,
          'reason': envelope.result.reason,
          'capture_age_ms': lastLatencyMs,
          'exceeds_navigation_ttl': lastLatencyMs! >= DecisionReducer.ttlMs,
          'executed': false,
        };
        _speakDevelopmentResult(envelope.result, raw.capturedMs);
      }
      latencies.add(lastLatencyMs!);
      if (latencies.length > 200) latencies.removeAt(0);
      usage = envelope.usage;
      metrics.response(lastLatencyMs!, frame.jpeg.length, envelope.usage);
      queue.success();
      reporter.analysisSucceeded();
      status = _diagnostic
          ? 'Development: JSON valid; TTS aktif'
          : 'Aktif — prototype';
      _emit(policy.offer(decision, clock()));
    } catch (error) {
      if (session != _session || !active) return;
      final failure = error is NavigationApiFailure ? error : null;
      if (failure?.kind != ApiFailureKind.cancelled) {
        reporter.analysisFailed(
          failure?.kind == ApiFailureKind.timeout || error is TimeoutException
              ? 'NETWORK_TIMEOUT'
              : 'VISION_PROVIDER_UNAVAILABLE',
        );
      }
      rejected++;
      metrics.errors++;
      _stopDecision('api_or_validation_failure');
      queue.backoff(clock(), retryAfterMs: failure?.retryAfterMs);
      status = failure == null
          ? 'Hasil ditolak; tetap berhenti'
          : 'Gemini: ${failure.kind.name}; tetap berhenti';
      if (failure?.kind == ApiFailureKind.auth ||
          failure?.kind == ApiFailureKind.unavailable) {
        await _shutdown(
          'Model/key tidak tersedia. Masukkan key valid lalu mulai ulang.',
        );
      }
    } finally {
      queue.complete();
      if (session == _session) _notify();
    }
  }

  void _stopDecision(String reason) {
    reducer.forceStop(reason);
    if (_diagnostic && _developmentSpeechIdentity != null) {
      ++_speechEpoch;
      _developmentSpeechIdentity = null;
      unawaited(speech.stop().catchError((Object _) => _speechFailure()));
    }
    _emit(policy.offer(decision, clock()));
  }

  // Explicit development override: speak validated results even beyond normal TTL.
  // Never changes the normal reducer, and never survives session cancellation.
  void _speakDevelopmentResult(NavigationResult result, int captureMs) {
    final now = clock();
    if (!active ||
        !_diagnostic ||
        _disposed ||
        result.identity == _developmentSpeechIdentity) {
      return;
    }
    if (result.movement &&
        _developmentSpeechMs != null &&
        now - _developmentSpeechMs! < 3000) {
      return;
    }
    _developmentSpeechIdentity = result.identity;
    _developmentSpeechMs = now;
    final epoch = ++_speechEpoch;
    final session = _session;
    unawaited(() async {
      try {
        await speech.stop();
        if (!active ||
            !_diagnostic ||
            _disposed ||
            session != _session ||
            epoch != _speechEpoch) {
          return;
        }
        await speech.speak(
          localizedGuidance(
            _speechCopy,
            result.command,
            result.clock,
            result.reason,
            result.text,
          ),
        );
        if (session == _session && epoch == _speechEpoch) {
          metrics.spoken(result.movement ? clock() - captureMs : null);
        }
      } catch (_) {
        if (session == _session && epoch == _speechEpoch) _speechFailure();
      }
    }());
  }

  void chooseBranch(int clockDirection) {
    if (!active || _diagnostic) return;
    reducer.chooseBranch(clockDirection);
    _notify();
  }

  void repeat() => _emit(policy.repeat(decision, clock()));
  void _emit(SpeechAction? action) {
    if (action == null || _diagnostic) return;
    final epoch = ++_speechEpoch;
    final session = _session;
    unawaited(() async {
      try {
        if (action.interrupt) await speech.stop();
        if (epoch != _speechEpoch || session != _session || _disposed) return;
        if (action.decision.movement &&
            (!active ||
                clock() >= action.decision.validUntil ||
                action.decision.version != decision.version)) {
          return;
        }
        await speech.speak(
          localizedGuidance(
            _speechCopy,
            action.decision.command,
            action.decision.clock,
            action.decision.reason,
            action.decision.text,
          ),
        );
        if (session == _session) {
          metrics.spoken(
            action.decision.movement
                ? clock() - (action.decision.validUntil - DecisionReducer.ttlMs)
                : null,
          );
        }
      } catch (_) {
        if (session == _session && epoch == _speechEpoch) {
          _speechFailure();
        }
      }
    }());
  }

  void _speechFailure() {
    if (_disposed || (!active && !starting)) return;
    reducer.forceStop('tts_failure');
    unawaited(HapticFeedback.vibrate());
    unawaited(
      _halt().then((_) {
        status = 'Suara gagal. Navigasi dinonaktifkan.';
        _notify();
      }),
    );
  }

  Future<void> _shutdown(String message) async {
    final endingSession = _session + 1;
    await _halt();
    if (_session != endingSession || _disposed) return;
    status = message;
    _emit(policy.repeat(decision, clock()));
    _notify();
  }

  Future<void> stop() {
    reporter.endSession();
    return _halt();
  }

  // A retry needs fresh camera resources but belongs to the same dashboard session.
  Future<void> _halt() async {
    ++_session;
    ++_speechEpoch;
    active = false;
    starting = false;
    _timer?.cancel();
    _timer = null;
    scheduler.cancelSession();
    final api = _api;
    _api = null;
    api?.dispose();
    final oldSource = source;
    source = null;
    final subscription = _subscription;
    _subscription = null;
    reducer.forceStop('session_stopped');
    status = 'Tidak aktif';
    _notify();
    await subscription?.cancel();
    try {
      await oldSource?.stop();
    } catch (_) {
      /* Camera already disconnected. */
    }
    try {
      await speech.stop();
    } catch (_) {
      /* No further movement speech. */
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    if (_ownsReporter) reporter.dispose();
    super.dispose();
  }
}

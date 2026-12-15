import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'package:http/http.dart' as http;
import 'frame_source.dart';
import 'navigation_result.dart';
import 'request_trace.dart';

enum ApiFailureKind {
  auth,
  quota,
  transport,
  timeout,
  rejected,
  malformed,
  unavailable,
  cancelled,
}

class NavigationApiFailure implements Exception {
  const NavigationApiFailure(this.kind, {this.retryAfterMs});
  final ApiFailureKind kind;
  final int? retryAfterMs;
  @override
  String toString() => 'Gemini: ${kind.name}';
}

class AnalysisEnvelope {
  const AnalysisEnvelope(this.result, this.frame, this.receivedMs, this.usage);
  final NavigationResult result;
  final CameraFrame frame;
  final int receivedMs;
  final Map<String, dynamic> usage;
}

abstract interface class NavigationApi {
  Future<AnalysisEnvelope> analyze(
    CameraFrame frame,
    Map<String, dynamic> context,
  );
  void cancel();
  void dispose();
}

class GeminiNavigationClient implements NavigationApi {
  GeminiNavigationClient({
    required String apiKey,
    required this.prompt,
    required this.schema,
    required this.nowMs,
    http.Client? transport,
    this.timeout = const Duration(seconds: 3),
    this.onTrace,
  }) : _apiKey = apiKey,
       _transport = transport ?? http.Client();
  static const model = 'gemini-3.5-flash-lite';
  String _apiKey;
  final String prompt;
  final Map<String, dynamic> schema;
  final int Function() nowMs;
  final http.Client _transport;
  final Duration timeout;
  final void Function(Map<String, Object?>)? onTrace;
  Completer<void>? _abort;
  bool _disposed = false;

  /// Metadata access only; image/schema compatibility still needs a live smoke test.
  Future<void> verifyAccess() async {
    if (_abort != null) throw StateError('Only one request can be active.');
    if (_disposed || _apiKey.isEmpty) {
      throw const NavigationApiFailure(ApiFailureKind.auth);
    }
    final abort = Completer<void>();
    _abort = abort;
    final trace = RequestTrace(
      operation: 'model_preflight',
      startedMs: nowMs(),
      nowMs: nowMs,
      onUpdate: onTrace,
    );
    trace.mark('sending');
    try {
      final request = http.AbortableRequest(
        'GET',
        Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model',
        ),
        abortTrigger: abort.future,
      );
      request.followRedirects = false;
      request.headers['x-goog-api-key'] = _apiKey;
      final response = await _send(request, trace).timeout(
        timeout,
        onTimeout: () {
          if (!abort.isCompleted) abort.complete();
          throw const NavigationApiFailure(ApiFailureKind.timeout);
        },
      );
      if (_disposed || abort.isCompleted) {
        throw const NavigationApiFailure(ApiFailureKind.cancelled);
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const NavigationApiFailure(ApiFailureKind.auth);
      }
      if (response.statusCode != 200) {
        throw const NavigationApiFailure(ApiFailureKind.unavailable);
      }
      trace.mark('response_envelope');
      final metadata = jsonDecode(response.body) as Map<String, dynamic>;
      if (metadata['name'] != 'models/$model' ||
          !(metadata['supportedGenerationMethods'] as List<dynamic>).contains(
            'generateContent',
          )) {
        throw const NavigationApiFailure(ApiFailureKind.unavailable);
      }
      trace.mark('complete');
    } on NavigationApiFailure catch (failure) {
      trace.mark('failed', error: failure.kind.name);
      rethrow;
    } catch (_) {
      trace.mark('failed', error: 'unavailable');
      throw const NavigationApiFailure(ApiFailureKind.unavailable);
    } finally {
      if (identical(_abort, abort)) _abort = null;
    }
  }

  @override
  Future<AnalysisEnvelope> analyze(
    CameraFrame frame,
    Map<String, dynamic> context,
  ) async {
    if (_disposed || _apiKey.isEmpty) {
      throw const NavigationApiFailure(ApiFailureKind.auth);
    }
    if (_abort != null) throw StateError('Only one request can be active.');
    final abort = Completer<void>();
    _abort = abort;
    final trace = RequestTrace(
      operation: 'image_analysis',
      startedMs: nowMs(),
      nowMs: nowMs,
      onUpdate: onTrace,
      captureMs: frame.capturedMs,
      jpegBytes: frame.jpeg.length,
    );
    trace.mark('sending');
    final request = http.AbortableRequest(
      'POST',
      Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent',
      ),
      abortTrigger: abort.future,
    );
    request.followRedirects = false;
    request.headers.addAll({
      'x-goog-api-key': _apiKey,
      'Content-Type': 'application/json',
    });
    request.body = jsonEncode({
      'systemInstruction': {
        'parts': [
          {'text': prompt},
        ],
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {
              'text': jsonEncode({
                'frame_id': frame.id,
                'session_id': frame.sessionId,
                'context': context,
              }),
            },
            {
              'inlineData': {
                'mimeType': 'image/jpeg',
                'data': base64Encode(frame.jpeg),
              },
            },
          ],
        },
      ],
      'generationConfig': {
        'responseMimeType': 'application/json',
        'responseJsonSchema': schema,
        'maxOutputTokens': 1024,
      },
    });
    try {
      final response = await _send(request, trace).timeout(
        timeout,
        onTimeout: () {
          if (!abort.isCompleted) abort.complete();
          throw const NavigationApiFailure(ApiFailureKind.timeout);
        },
      );
      if (_disposed || abort.isCompleted) {
        throw const NavigationApiFailure(ApiFailureKind.cancelled);
      }
      if (response.statusCode != 200) {
        final retrySeconds = int.tryParse(
          response.headers['retry-after'] ?? '',
        );
        DateTime? retryDate;
        try {
          retryDate = HttpDate.parse(response.headers['retry-after'] ?? '');
        } catch (_) {
          /* Numeric or absent header. */
        }
        final delay = retrySeconds != null
            ? retrySeconds * 1000
            : retryDate?.difference(DateTime.now()).inMilliseconds;
        throw NavigationApiFailure(switch (response.statusCode) {
          401 || 403 => ApiFailureKind.auth,
          404 => ApiFailureKind.unavailable,
          429 => ApiFailureKind.quota,
          >= 500 => ApiFailureKind.transport,
          _ => ApiFailureKind.rejected,
        }, retryAfterMs: delay);
      }
      trace.mark('response_envelope');
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final candidates = body['candidates'] as List<dynamic>?;
      if (candidates == null || candidates.isEmpty) {
        throw const NavigationApiFailure(ApiFailureKind.rejected);
      }
      final candidate = candidates.first as Map<String, dynamic>;
      trace.mark(
        'candidate',
        finish: candidate['finishReason'] is String
            ? candidate['finishReason'] as String
            : 'UNKNOWN',
      );
      if (candidate['finishReason'] != 'STOP') {
        throw const NavigationApiFailure(ApiFailureKind.rejected);
      }
      final content = candidate['content'] as Map<String, dynamic>;
      final parts = content['parts'] as List<dynamic>;
      final text = parts
          .where((p) => (p as Map<String, dynamic>)['thought'] != true)
          .map((p) => (p as Map<String, dynamic>)['text'] as String? ?? '')
          .join();
      trace.mark('navigation_contract');
      final result = NavigationResult.parse(jsonDecode(text));
      if (result.frameId != frame.id) {
        throw const FormatException('Frame identity mismatch.');
      }
      final envelope = AnalysisEnvelope(
        result,
        frame,
        nowMs(),
        body['usageMetadata'] as Map<String, dynamic>? ?? {},
      );
      trace.mark('complete');
      return envelope;
    } on NavigationApiFailure catch (failure) {
      trace.mark('failed', error: failure.kind.name);
      rethrow;
    } on http.RequestAbortedException {
      trace.mark('failed', error: 'cancelled');
      throw const NavigationApiFailure(ApiFailureKind.cancelled);
    } on http.ClientException {
      trace.mark('failed', error: 'transport');
      throw const NavigationApiFailure(ApiFailureKind.transport);
    } catch (_) {
      trace.mark('failed', error: 'malformed');
      throw const NavigationApiFailure(ApiFailureKind.malformed);
    } finally {
      if (identical(_abort, abort)) _abort = null;
    }
  }

  Future<http.Response> _send(
    http.BaseRequest request,
    RequestTrace trace,
  ) async {
    final streamed = await _transport.send(request);
    if (!_disposed && _abort?.isCompleted == false) {
      trace.mark('headers_received', status: streamed.statusCode);
    }
    final response = await http.Response.fromStream(streamed);
    if (!_disposed && _abort?.isCompleted == false) trace.mark('body_received');
    return response;
  }

  @override
  void cancel() {
    final abort = _abort;
    if (abort != null && !abort.isCompleted) abort.complete();
  }

  @override
  void dispose() {
    _disposed = true;
    _apiKey = '';
    cancel();
    _transport.close();
  }
}

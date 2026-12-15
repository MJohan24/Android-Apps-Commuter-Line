/// Allowlisted request telemetry. No response bodies, credentials, or images.
class RequestTrace {
  RequestTrace({
    required this.operation,
    required this.startedMs,
    required this.nowMs,
    this.onUpdate,
    this.captureMs,
    this.jpegBytes,
  });
  final String operation;
  final int startedMs;
  final int Function() nowMs;
  final void Function(Map<String, Object?>)? onUpdate;
  final int? captureMs;
  final int? jpegBytes;
  String phase = 'sending';
  String? failedPhase;
  int? httpStatus;
  int? headersMs;
  int? bodyMs;
  int? finishedMs;
  String? finishReason;
  String? errorKind;

  void mark(String next, {int? status, String? finish, String? error}) {
    if (finishedMs != null) return;
    if (next == 'failed') failedPhase = phase;
    phase = next;
    httpStatus = status ?? httpStatus;
    if (finish != null) {
      finishReason =
          const {
            'STOP',
            'MAX_TOKENS',
            'SAFETY',
            'RECITATION',
            'OTHER',
            'BLOCKLIST',
            'PROHIBITED_CONTENT',
            'SPII',
            'MALFORMED_FUNCTION_CALL',
            'IMAGE_SAFETY',
            'UNEXPECTED_TOOL_CALL',
          }.contains(finish)
          ? finish
          : 'UNKNOWN';
    }
    errorKind = error ?? errorKind;
    if (next == 'headers_received') headersMs = nowMs();
    if (next == 'body_received') bodyMs = nowMs();
    if (next == 'complete' || next == 'failed') finishedMs = nowMs();
    onUpdate?.call(Map.unmodifiable(snapshot()));
  }

  Map<String, Object?> snapshot() {
    final end = finishedMs ?? nowMs();
    return {
      'operation': operation,
      'phase': phase,
      'failed_phase': failedPhase,
      'http_status': httpStatus,
      'request_elapsed_ms': end - startedMs,
      'headers_after_ms': headersMs == null ? null : headersMs! - startedMs,
      'body_after_ms': bodyMs == null ? null : bodyMs! - startedMs,
      'capture_age_ms': captureMs == null ? null : end - captureMs!,
      'jpeg_bytes': jpegBytes,
      'finish_reason': finishReason,
      'error_kind': errorKind,
    };
  }
}

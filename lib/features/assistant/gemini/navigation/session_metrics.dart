import 'dart:math' as math;

/// Bounded diagnostics only. Never store frame bytes, credentials, or locations.
class SessionMetrics {
  SessionMetrics(this.startedMs);
  final int startedMs;
  int uploadedBytes = 0;
  int inputTokens = 0;
  int outputTokens = 0;
  int thoughtTokens = 0;
  int utterances = 0;
  int errors = 0;
  final resultAges = <int>[];
  final speechAges = <int>[];
  void response(int age, int bytes, Map<String, dynamic> usage) {
    uploadedBytes += bytes;
    for (final pair in [
      ('promptTokenCount', 0),
      ('candidatesTokenCount', 1),
      ('thoughtsTokenCount', 2),
    ]) {
      final value = usage[pair.$1];
      if (value is! int || value < 0) continue;
      switch (pair.$2) {
        case 0:
          inputTokens += value;
        case 1:
          outputTokens += value;
        case 2:
          thoughtTokens += value;
      }
    }
    _add(resultAges, age);
  }

  void spoken(int? age) {
    utterances++;
    if (age != null) _add(speechAges, age);
  }

  void _add(List<int> values, int value) {
    values.add(value);
    if (values.length > 200) values.removeAt(0);
  }

  int? percentile(List<int> values, double percent) {
    if (values.isEmpty) return null;
    final sorted = values.toList()..sort();
    return sorted[(sorted.length * percent).ceil().clamp(1, sorted.length) - 1];
  }

  Map<String, dynamic> snapshot(
    int now, {
    required int captured,
    required int selected,
    required int skipped,
  }) {
    final seconds = math.max(1, now - startedMs) / 1000;
    return {
      'model': 'gemini-3.5-flash-lite',
      'schema_version': '1.0',
      'prompt_version': '1.0',
      'captured': captured,
      'captured_candidates_per_second': captured / seconds,
      'selected': selected,
      'skipped': skipped,
      'requests_per_second': selected / seconds,
      'uploaded_bytes_successful_responses': uploadedBytes,
      'input_tokens_reported': inputTokens,
      'output_tokens_reported': outputTokens,
      'thought_tokens_reported': thoughtTokens,
      'errors': errors,
      'utterances': utterances,
      'utterances_per_minute': utterances * 60 / seconds,
      'result_age_p50_ms_last_200': percentile(resultAges, .5),
      'result_age_p95_ms_last_200': percentile(resultAges, .95),
      'speech_age_p95_ms_last_200': percentile(speechAges, .95),
    };
  }
}

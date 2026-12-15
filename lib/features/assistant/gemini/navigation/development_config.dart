import 'package:flutter/foundation.dart';

/// Optional debug-build credential. Extractable from the APK; not production security.
/// Never print it, include it in diagnostics, or bundle the config JSON as an asset.
const developmentApiKey = kDebugMode
    ? String.fromEnvironment('GEMINI_API_KEY')
    : '';

String sessionApiKey(String manualKey, String embeddedKey) =>
    manualKey.trim().isNotEmpty ? manualKey.trim() : embeddedKey.trim();

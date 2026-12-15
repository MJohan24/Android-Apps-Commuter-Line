import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

import '../../../home/data/krl_station_locations.dart';
import '../../../home/domain/services/nearest_krl_station.dart';

/// Reports Camera Guide sessions and failures to the admin dashboard backend.
///
/// Never sends images. Disabled unless ADMIN_API_BASE_URL is defined, and a
/// failure to report never disturbs the camera guide.
class AdminCameraReporter {
  AdminCameraReporter({
    http.Client? client,
    String baseUrl = const String.fromEnvironment('ADMIN_API_BASE_URL'),
    this.fallbackStationCode = const String.fromEnvironment(
      'ADMIN_STATION_CODE',
      defaultValue: 'MRI',
    ),
    Future<String?> Function(String key)? readToken,
    Future<void> Function(String key, String value)? writeToken,
    Future<void> Function(String key)? deleteToken,
    Future<String?> Function()? nearestStationName,
  }) : baseUrl = _normalizeBaseUrl(baseUrl),
       _client = client ?? http.Client(),
       _ownsClient = client == null,
       _readToken = readToken ?? _storedToken,
       _writeToken = writeToken ?? _storeToken,
       _deleteToken = deleteToken ?? _forgetToken,
       _nearestStationName = nearestStationName ?? _nearbyStation;

  static const _timeout = Duration(seconds: 60); // a sleeping host needs ~1 min
  static const _storage = FlutterSecureStorage();
  static Future<String?> _storedToken(String key) => _storage.read(key: key);
  static Future<void> _storeToken(String key, String value) =>
      _storage.write(key: key, value: value);
  static Future<void> _forgetToken(String key) => _storage.delete(key: key);
  static String _normalizeBaseUrl(String raw) =>
      raw.trim().replaceFirst(RegExp(r'/+$'), '');

  final String baseUrl;
  final String fallbackStationCode;
  final http.Client _client;
  final bool _ownsClient;
  final Future<String?> Function(String) _readToken;
  final Future<void> Function(String, String) _writeToken;
  final Future<void> Function(String) _deleteToken;
  final Future<String?> Function() _nearestStationName;

  String? _userId;
  String? _displayName;
  String? _phone;
  String? _sessionId;
  String? _lastReportedSessionId;
  bool _cameraInitFailureReported = false;
  bool _analysisFailing = false;
  bool _disposed = false;
  // Events must reach the server in the order they happened.
  Future<void> _queue = Future.value();

  bool get enabled => baseUrl.isNotEmpty;
  bool get hasSession => _sessionId != null;

  /// Completes when everything queued so far has been sent.
  Future<void> get idle => _queue;

  void setUser({String? id, String? name, String? phone}) {
    _userId = id;
    _displayName = name;
    _phone = phone;
  }

  void startSession() {
    if (!enabled || _disposed || _sessionId != null) return;
    final sessionId = _uuid();
    final startedAt = _now();
    _sessionId = sessionId;
    _cameraInitFailureReported = false;
    _analysisFailing = false;
    final userId = _userId;
    final displayName = _displayName?.trim();
    final phone = _phone?.trim();
    _enqueue(() async {
      await _authorized((token) async {
        final stationId = await _stationId(token);
        await _post('/ingest/sessions', token, {
          'externalSessionId': sessionId,
          'externalUserId': userId ?? 'guest-${token.substring(0, 16)}',
          'displayName': displayName != null && displayName.isNotEmpty
              ? displayName
              : 'Pengguna tamu',
          if (phone != null &&
              RegExp(r'^\+?[0-9][0-9 ()-]{5,31}$').hasMatch(phone))
            'phone': phone,
          'stationId': stationId,
          'stationConfirmed': true,
          'startedAt': startedAt,
          'source': 'MOBILE',
        });
      });
      _lastReportedSessionId = sessionId;
    });
  }

  void cameraInitFailed() {
    if (!hasSession || _cameraInitFailureReported) return;
    _cameraInitFailureReported = true;
    _event('CAMERA_INIT_FAILED', errorCode: 'CAMERA_INITIALIZATION_FAILED');
  }

  void analysisFailed(String errorCode) {
    if (!hasSession) return;
    _analysisFailing = true;
    _event('ANALYSIS_FAILED', errorCode: errorCode);
  }

  void analysisSucceeded() {
    if (!_analysisFailing) return;
    _analysisFailing = false;
    _event('ANALYSIS_RECOVERED');
  }

  void endSession() {
    _event('SESSION_ENDED');
    _sessionId = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_ownsClient) {
      unawaited(_queue.whenComplete(_client.close));
    }
  }

  void _event(String type, {String? errorCode}) {
    final sessionId = _sessionId;
    if (!enabled || _disposed || sessionId == null) return;
    final eventId = _uuid();
    final occurredAt = _now();
    _enqueue(() async {
      if (_lastReportedSessionId != sessionId) return;
      await _authorized(
        (token) => _post('/ingest/events', token, {
          'eventId': eventId,
          'externalSessionId': sessionId,
          'type': type,
          'errorCode': ?errorCode,
          'occurredAt': occurredAt,
        }),
      );
    });
  }

  void _enqueue(Future<void> Function() job) {
    _queue = _queue.then((_) => job()).catchError((Object error) {
      if (kDebugMode && error is! _AdminApiException) {
        debugPrint('AdminCameraReporter gagal: ${error.runtimeType}');
      }
    });
  }

  // A token is only valid on the dashboard that issued it.
  String get _tokenKey => 'admin_installation_token@$baseUrl';

  Future<T> _authorized<T>(Future<T> Function(String token) send) async {
    final token = await _token();
    try {
      return await send(token);
    } on _AdminApiException catch (error) {
      if (error.statusCode != 401) rethrow;
      await _deleteToken(_tokenKey);
      return send(await _token());
    }
  }

  Future<String> _token() async {
    final stored = await _readToken(_tokenKey);
    if (stored != null && stored.trim().isNotEmpty) return stored;
    final data = await _post('/installations', null, const {});
    final token = data['token'] as String;
    await _writeToken(_tokenKey, token);
    return token;
  }

  Future<String> _stationId(String token) async {
    const path = '/ingest/stations';
    final response = await _client
        .get(
          Uri.parse('$baseUrl$path'),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(_timeout);
    final items = (_decode(path, response)['items'] as List)
        .cast<Map<String, dynamic>>();
    final nearby = (await _nearestStationName())?.toLowerCase();
    final match = items.firstWhere(
      (item) => (item['name'] as String).toLowerCase() == nearby,
      orElse: () =>
          items.firstWhere((item) => item['code'] == fallbackStationCode),
    );
    return match['id'] as String;
  }

  Future<Map<String, dynamic>> _post(
    String path,
    String? token,
    Map<String, Object> body,
  ) async {
    final response = await _client
        .post(
          Uri.parse('$baseUrl$path'),
          headers: {
            'Content-Type': 'application/json',
            if (token != null) 'Authorization': 'Bearer $token',
          },
          body: jsonEncode(body),
        )
        .timeout(_timeout);
    return _decode(path, response);
  }

  Map<String, dynamic> _decode(String path, http.Response response) {
    if (kDebugMode) {
      debugPrint('AdminCameraReporter $path -> ${response.statusCode}');
    }
    if (response.statusCode >= 300) {
      throw _AdminApiException(response.statusCode);
    }
    return (jsonDecode(response.body) as Map<String, dynamic>)['data']
        as Map<String, dynamic>;
  }

  static Future<String?> _nearbyStation() async {
    try {
      final position = await Geolocator.getLastKnownPosition();
      if (position == null) return null;
      return NearestKrlStation.findNearby(
        latitude: position.latitude,
        longitude: position.longitude,
        accuracyMeters: position.accuracy,
        timestamp: position.timestamp,
        now: DateTime.now(),
        stations: krlStationLocations,
      )?.station.name;
    } catch (_) {
      return null;
    }
  }

  static String _now() => DateTime.now().toUtc().toIso8601String();

  static String _uuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

class _AdminApiException extends http.ClientException {
  _AdminApiException(this.statusCode) : super('Admin API $statusCode');

  final int statusCode;
}

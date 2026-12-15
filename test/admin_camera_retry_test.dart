import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:timetable/features/assistant/data/services/admin_camera_reporter.dart';
import 'package:timetable/features/assistant/gemini/navigation/frame_source.dart';
import 'package:timetable/features/assistant/gemini/navigation/gemini_navigation_client.dart';
import 'package:timetable/features/assistant/gemini/navigation/navigation_controller.dart';
import 'package:timetable/features/assistant/gemini/navigation/speech_output.dart';

void main() {
  test('three consecutive analysis failures reach the dashboard', () async {
    final events = <Map<String, dynamic>>[];
    final reporter = makeReporter(
      MockClient((request) async {
        if (request.url.path.endsWith('/stations')) {
          return jsonResponse({
            'items': [
              {'id': 'manggarai', 'code': 'MRI', 'name': 'Manggarai'},
            ],
          });
        }
        if (request.url.path.endsWith('/events')) {
          events.add(jsonDecode(request.body) as Map<String, dynamic>);
        }
        return jsonResponse({}, status: 201);
      }),
    );
    addTearDown(reporter.dispose);

    reporter.startSession();
    reporter.analysisFailed('NETWORK_TIMEOUT');
    reporter.analysisFailed('NETWORK_TIMEOUT');
    reporter.analysisFailed('NETWORK_TIMEOUT');
    reporter.analysisFailed('VISION_PROVIDER_UNAVAILABLE');
    reporter.analysisSucceeded();
    reporter.analysisFailed('NETWORK_TIMEOUT');
    reporter.endSession();
    await reporter.idle;

    expect(events.map((event) => [event['type'], event['errorCode']]), [
      ['ANALYSIS_FAILED', 'NETWORK_TIMEOUT'],
      ['ANALYSIS_FAILED', 'NETWORK_TIMEOUT'],
      ['ANALYSIS_FAILED', 'NETWORK_TIMEOUT'],
      ['ANALYSIS_FAILED', 'VISION_PROVIDER_UNAVAILABLE'],
      ['ANALYSIS_RECOVERED', null],
      ['ANALYSIS_FAILED', 'NETWORK_TIMEOUT'],
      ['SESSION_ENDED', null],
    ]);
  });

  test(
    'camera retries raise one alert and Stop closes the dashboard session',
    () async {
      final sessions = <Map<String, dynamic>>[];
      final events = <Map<String, dynamic>>[];
      final reporter = makeReporter(
        MockClient((request) async {
          switch (request.url.path) {
            case '/api/v1/ingest/stations':
              return jsonResponse({
                'items': [
                  {'id': 'manggarai', 'code': 'MRI', 'name': 'Manggarai'},
                ],
              });
            case '/api/v1/ingest/sessions':
              sessions.add(jsonDecode(request.body) as Map<String, dynamic>);
              return jsonResponse({}, status: 201);
            case '/api/v1/ingest/events':
              events.add(jsonDecode(request.body) as Map<String, dynamic>);
              return jsonResponse({}, status: 201);
            default:
              fail('Unexpected request: ${request.method} ${request.url.path}');
          }
        }),
      );
      final controller = makeController(reporter);
      addTearDown(reporter.dispose);
      addTearDown(controller.dispose);

      await controller.start('test-key');
      await controller.start('test-key');
      await reporter.idle;
      expect(controller.active, isFalse);
      expect(controller.starting, isFalse);
      expect(controller.canStop, isTrue);
      expect(sessions, hasLength(1));
      expect(events.map((event) => event['type']), ['CAMERA_INIT_FAILED']);

      await controller.stop();
      await reporter.idle;
      expect(controller.canStop, isFalse);
      expect(events.map((event) => event['type']), [
        'CAMERA_INIT_FAILED',
        'SESSION_ENDED',
      ]);
      expect(events.map((event) => event['externalSessionId']).toSet(), {
        sessions.single['externalSessionId'],
      });

      await controller.start('test-key');
      await controller.stop();
      await reporter.idle;
      expect(sessions, hasLength(2));
      expect(events.skip(2).map((event) => event['type']), [
        'CAMERA_INIT_FAILED',
        'SESSION_ENDED',
      ]);
      expect(
        events.last['externalSessionId'],
        sessions.last['externalSessionId'],
      );
      expect(
        sessions.last['externalSessionId'],
        isNot(sessions.first['externalSessionId']),
      );
    },
  );

  test(
    'registers again once after HTTP 401 and reports the camera session',
    () async {
      const baseUrl = 'https://dashboard.example/api/v1';
      const tokenKey = 'admin_installation_token@$baseUrl';
      const oldToken = 'stored-test-token-123456';
      const newToken = 'new-installation-token-123456';
      const storage = FlutterSecureStorage();
      FlutterSecureStorage.setMockInitialValues({tokenKey: oldToken});
      final requests = <http.Request>[];
      final tokenAtRegistration = <String?>[];
      final reporter = AdminCameraReporter(
        baseUrl: baseUrl,
        nearestStationName: () async => null,
        client: MockClient((request) async {
          requests.add(request);
          switch (request.url.path) {
            case '/api/v1/ingest/stations':
              if (request.headers['Authorization'] == 'Bearer $oldToken') {
                return http.Response('', 401);
              }
              return jsonResponse({
                'items': [
                  {'id': 'manggarai', 'code': 'MRI', 'name': 'Manggarai'},
                ],
              });
            case '/api/v1/installations':
              tokenAtRegistration.add(await storage.read(key: tokenKey));
              return jsonResponse({'token': newToken}, status: 201);
            case '/api/v1/ingest/sessions':
            case '/api/v1/ingest/events':
              return jsonResponse({}, status: 201);
            default:
              fail('Unexpected request: ${request.method} ${request.url.path}');
          }
        }),
      );
      final controller = makeController(reporter);
      addTearDown(reporter.dispose);

      try {
        await controller.start('test-key');
        await controller.start('test-key');
      } finally {
        controller.dispose();
      }
      await reporter.idle;

      expect(requests.map((request) => request.url.path), [
        '/api/v1/ingest/stations',
        '/api/v1/installations',
        '/api/v1/ingest/stations',
        '/api/v1/ingest/sessions',
        '/api/v1/ingest/events',
        '/api/v1/ingest/events',
      ]);
      expect(requests.map((request) => request.headers['Authorization']), [
        'Bearer $oldToken',
        null,
        ...List.filled(4, 'Bearer $newToken'),
      ]);
      expect(tokenAtRegistration, [null]);
      expect(await storage.read(key: tokenKey), newToken);
      expect(
        requests.skip(4).map((request) => jsonDecode(request.body)['type']),
        ['CAMERA_INIT_FAILED', 'SESSION_ENDED'],
      );
    },
  );

  test('retry keeps the same event ID and timestamp', () async {
    const baseUrl = 'https://dashboard.example/api/v1';
    const oldToken = 'stored-test-token-123456';
    const newToken = 'new-test-token-123456';
    FlutterSecureStorage.setMockInitialValues({
      'admin_installation_token@$baseUrl': oldToken,
    });
    final events = <http.Request>[];
    final reporter = AdminCameraReporter(
      baseUrl: baseUrl,
      nearestStationName: () async => null,
      client: MockClient((request) async {
        switch (request.url.path) {
          case '/api/v1/ingest/stations':
            return jsonResponse({
              'items': [
                {'id': 'manggarai', 'code': 'MRI', 'name': 'Manggarai'},
              ],
            });
          case '/api/v1/ingest/sessions':
            return jsonResponse({}, status: 201);
          case '/api/v1/installations':
            return jsonResponse({'token': newToken}, status: 201);
          case '/api/v1/ingest/events':
            events.add(request);
            return http.Response('', 401);
          default:
            fail('Unexpected request: ${request.method} ${request.url.path}');
        }
      }),
    );
    addTearDown(reporter.dispose);

    reporter.startSession();
    reporter.cameraInitFailed();
    await reporter.idle;

    expect(events.map((request) => request.headers['Authorization']), [
      'Bearer $oldToken',
      'Bearer $newToken',
    ]);
    expect(events.last.body, events.first.body);
  });

  for (final status in [401, 403, 429]) {
    test('rejected session HTTP $status does not send orphan events', () async {
      const baseUrl = 'https://dashboard.example/api/v1';
      const tokenKey = 'admin_installation_token@$baseUrl';
      FlutterSecureStorage.setMockInitialValues({
        tokenKey: 'stored-test-token-123456',
      });
      final paths = <String>[];
      final reporter = AdminCameraReporter(
        baseUrl: baseUrl,
        nearestStationName: () async => null,
        client: MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path == '/api/v1/installations') {
            return jsonResponse({
              'token': 'new-test-token-123456',
            }, status: 201);
          }
          return http.Response('', status);
        }),
      );
      addTearDown(reporter.dispose);

      reporter.startSession();
      reporter.cameraInitFailed();
      reporter.endSession();
      await reporter.idle;

      expect(paths, [
        '/api/v1/ingest/stations',
        if (status == 401) ...[
          '/api/v1/installations',
          '/api/v1/ingest/stations',
        ],
      ]);
    });
  }
}

NavigationController makeController(AdminCameraReporter reporter) =>
    NavigationController(
      speech: _SilentSpeech(),
      apiFactory: (_, _) async => _UnusedNavigationApi(),
      sourceFactory: (_, _) => _DeniedCamera(),
      reporter: reporter,
    );

AdminCameraReporter makeReporter(http.Client transport) => AdminCameraReporter(
  client: transport,
  baseUrl: 'https://dashboard.example/api/v1',
  readToken: (_) async => 'stored-test-token-123456',
  writeToken: (_, _) async => fail('The stored token should be reused'),
  nearestStationName: () async => null,
);

http.Response jsonResponse(Map<String, Object?> data, {int status = 200}) =>
    http.Response(jsonEncode({'data': data}), status);

class _DeniedCamera implements FrameSource {
  @override
  Stream<RawFrame> get frames => const Stream.empty();

  @override
  Future<void> start() async =>
      throw CameraException('CameraAccessDenied', 'Permission denied');

  @override
  Future<void> stop() async {}
}

class _SilentSpeech implements SpeechOutput {
  @override
  Future<void> initialize() async {}
  @override
  Future<void> speak(String text) async {}
  @override
  Future<void> stop() async {}
}

class _UnusedNavigationApi implements NavigationApi {
  @override
  Future<AnalysisEnvelope> analyze(
    CameraFrame frame,
    Map<String, dynamic> context,
  ) async => fail('Camera start failed before a frame was available');
  @override
  void cancel() {}
  @override
  void dispose() {}
}

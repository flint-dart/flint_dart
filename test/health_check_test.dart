import 'dart:convert';
import 'dart:io';

import 'package:flint_dart/flint_dart.dart';
import 'package:test/test.dart';

import 'helpers/fakes.dart';

Context _makeContext({
  String method = 'GET',
  String path = '/ready',
  CacheStore? cache,
}) {
  final raw = FakeHttpRequest(method: method, uri: Uri.parse(path));
  final req = Request(raw);
  final res = Response(raw.response, request: req);
  final ctx = Context(req: req, res: res);
  if (cache != null) {
    ctx.write<CacheStore>(cache);
  }
  return ctx;
}

void main() {
  group('HealthCheck', () {
    test('liveness returns 200 with service name', () async {
      final handler = HealthCheck.liveness(service: 'errands-api');
      final ctx = _makeContext(path: '/health');
      await handler(ctx);

      final rawRes = ctx.res!.raw as FakeHttpResponse;
      expect(rawRes.statusCode, 200);
      final body = jsonDecode(rawRes.buffer.toString()) as Map<String, dynamic>;
      expect(body['status'], 'ok');
      expect(body['service'], 'errands-api');
      expect(body['timestamp'], isA<String>());
    });

    test(
        'readiness returns 200 when db, cache, storage, and custom checks pass',
        () async {
      final handler = HealthCheck.readiness(
        dbPing: () async {},
        storagePing: () async => true,
        customChecks: {
          'queue': (_) => const HealthCheckResult.ok('queue'),
        },
      );

      final ctx = _makeContext(cache: MemoryCacheStore());
      await handler(ctx);

      final rawRes = ctx.res!.raw as FakeHttpResponse;
      expect(rawRes.statusCode, 200);
      final body = jsonDecode(rawRes.buffer.toString()) as Map<String, dynamic>;
      expect(body['status'], 'ok');
      final checks = body['checks'] as Map<String, dynamic>;
      expect(checks['database']['status'], 'ok');
      expect(checks['cache']['status'], 'ok');
      expect(checks['storage']['status'], 'ok');
      expect(checks['queue']['status'], 'ok');
    });

    test('readiness returns 503 when a dependency fails or times out',
        () async {
      final handler = HealthCheck.readiness(
        timeout: const Duration(milliseconds: 25),
        dbPing: () async => throw StateError('connection refused'),
        checkCache: false,
        storagePing: () async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          return true;
        },
      );

      final ctx = _makeContext();
      await handler(ctx);

      final rawRes = ctx.res!.raw as FakeHttpResponse;
      expect(rawRes.statusCode, HttpStatus.serviceUnavailable);
      final body = jsonDecode(rawRes.buffer.toString()) as Map<String, dynamic>;
      expect(body['status'], 'down');
      final checks = body['checks'] as Map<String, dynamic>;
      expect(checks['database']['status'], 'down');
      expect(checks['database']['detail'], contains('connection refused'));
      expect(checks['storage']['status'], 'down');
      expect(checks['storage']['detail'], contains('Timed out'));
    });

    test('Flint.healthCheck registers /health and /ready inline', () async {
      final app = Flint(autoConnectDb: false, enableSwaggerDocs: false);
      app.healthCheck(
        service: 'flint-test',
        checkDb: false,
        checkCache: true,
        checkStorage: false,
      );

      final healthReq = FakeHttpRequest(
        method: 'GET',
        uri: Uri.parse('/health'),
      );
      await app.handleRequest(healthReq);
      final healthRes = healthReq.response as FakeHttpResponse;
      expect(healthRes.statusCode, 200);
      expect(
        (jsonDecode(healthRes.buffer.toString())
            as Map<String, dynamic>)['service'],
        'flint-test',
      );

      final readyReq = FakeHttpRequest(
        method: 'GET',
        uri: Uri.parse('/ready'),
      );
      await app.handleRequest(readyReq);
      final readyRes = readyReq.response as FakeHttpResponse;
      expect(readyRes.statusCode, 200);
      final readyBody =
          jsonDecode(readyRes.buffer.toString()) as Map<String, dynamic>;
      expect(readyBody['status'], 'ok');
      expect(readyBody['checks']['cache']['status'], 'ok');
    });
  });
}

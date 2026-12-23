import 'dart:convert';

import 'package:flint_dart/flint_dart.dart';
import 'package:test/test.dart';

import 'helpers/fakes.dart';

void main() {
  group('RequestIdMiddleware', () {
    test('generates UUID v4, sets response header, and attaches ctx.requestId',
        () async {
      final app = Flint(autoConnectDb: false, enableSwaggerDocs: false);
      app.use(RequestIdMiddleware());
      app.get('/ping', (ctx) async {
        return ctx.res?.json({'requestId': ctx.requestId});
      });

      final client = FlintTestClient(app);
      final res = await client.get('/ping');

      expect(res.statusCode, 200);
      final headerId = res.header('x-request-id');
      expect(headerId, isNotNull);
      expect(
        RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
            .hasMatch(headerId!),
        isTrue,
      );
      expect(res.json()['requestId'], headerId);
    });

    test('reuses or ignores incoming x-request-id based on trustIncomingHeader',
        () async {
      final appTrusted = Flint(autoConnectDb: false, enableSwaggerDocs: false)
        ..use(RequestIdMiddleware(trustIncomingHeader: true))
        ..get('/id', (ctx) async => ctx.res?.send(ctx.requestId ?? ''));

      final trustedRes = await FlintTestClient(appTrusted).get(
        '/id',
        headers: {'x-request-id': 'req-from-edge-42'},
      );
      expect(trustedRes.body, 'req-from-edge-42');
      expect(trustedRes.header('x-request-id'), 'req-from-edge-42');

      final appUntrusted = Flint(autoConnectDb: false, enableSwaggerDocs: false)
        ..use(RequestIdMiddleware(
          trustIncomingHeader: false,
          idGenerator: () => 'generated-local-1',
        ))
        ..get('/id', (ctx) async => ctx.res?.send(ctx.requestId ?? ''));

      final untrustedRes = await FlintTestClient(appUntrusted).get(
        '/id',
        headers: {'x-request-id': 'spoofed-id'},
      );
      expect(untrustedRes.body, 'generated-local-1');
      expect(untrustedRes.header('x-request-id'), 'generated-local-1');
    });

    test('tolerates WebSocket contexts where ctx.res is null', () async {
      final mw = RequestIdMiddleware(idGenerator: () => 'ws-req-1');
      String? seenId;
      final handler = mw.handle((ctx) async {
        seenId = ctx.requestId;
        return null;
      });

      final raw = FakeHttpRequest(method: 'GET', uri: Uri.parse('/ws'));
      await handler(Context(req: Request(raw)));
      expect(seenId, 'ws-req-1');
    });
  });

  group('LoggerMiddleware', () {
    test('emits structured JSON logs with requestId and extraFields', () async {
      final logs = <String>[];
      final app = Flint(autoConnectDb: false, enableSwaggerDocs: false);
      app.use(RequestIdMiddleware(idGenerator: () => 'req-json-99'));
      app.use(LoggerMiddleware(
        structured: true,
        skip: (ctx) => ctx.req.path == '/health',
        extraFields: (ctx) => {'env': 'test'},
        sink: logs.add,
      ));
      app.get('/orders', (ctx) async => ctx.res?.json({'ok': true}));
      app.get('/health', (ctx) async => ctx.res?.send('ok'));

      final client = FlintTestClient(app);
      await client.get('/health');
      expect(logs, isEmpty);

      final res = await client.get('/orders');
      expect(res.statusCode, 200);
      expect(logs.length, 1);

      final parsed = jsonDecode(logs.single) as Map<String, dynamic>;
      expect(parsed['level'], 'info');
      expect(parsed['tag'], 'request');
      expect(parsed['method'], 'GET');
      expect(parsed['path'], '/orders');
      expect(parsed['status'], 200);
      expect(parsed['durationMs'], isA<int>());
      expect(parsed['requestId'], 'req-json-99');
      expect(parsed['env'], 'test');
    });

    test('includes requestId in plain-text logs when present', () async {
      final logs = <String>[];
      final app = Flint(autoConnectDb: false, enableSwaggerDocs: false);
      app.use(RequestIdMiddleware(idGenerator: () => 'req-txt-7'));
      app.use(LoggerMiddleware(sink: logs.add));
      app.get('/ping', (ctx) async => ctx.res?.send('pong'));

      await FlintTestClient(app).get('/ping');
      expect(logs.length, 1);
      expect(logs.single, contains('GET /ping status=200'));
      expect(logs.single, contains('requestId=req-txt-7'));
    });
  });
}

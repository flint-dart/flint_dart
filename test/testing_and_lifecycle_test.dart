import 'dart:async';

import 'package:flint_dart/flint_dart.dart';
import 'package:test/test.dart';

void main() {
  group('FlintTestClient', () {
    test('handles GET, JSON POST, query params, and bearer auth', () async {
      final app = Flint(autoConnectDb: false, enableSwaggerDocs: false);

      app.get('/items', (ctx) async {
        return ctx.res?.json({
          'page': ctx.req.query['page'],
          'auth': ctx.req.raw.headers.value('authorization'),
        });
      });

      app.post('/items', (ctx) async {
        final body = await ctx.req.json();
        ctx.res?.status(201);
        return ctx.res?.json({'created': body['name']});
      });

      final client = FlintTestClient(app)..withBearerToken('secret-jwt');

      final listRes = await client.get('/items', query: {'page': 2});
      expect(listRes.statusCode, 200);
      expect(listRes.json()['page'], '2');
      expect(listRes.json()['auth'], 'Bearer secret-jwt');

      final createRes = await client.post('/items', body: {'name': 'Widget'});
      expect(createRes.statusCode, 201);
      expect(createRes.json()['created'], 'Widget');
    });

    test('persists cookies across requests (works with CsrfMiddleware)',
        () async {
      final app = Flint(autoConnectDb: false, enableSwaggerDocs: false);
      app.use(CsrfMiddleware());
      app.get('/token', (ctx) async {
        return ctx.res?.json({'token': CsrfMiddleware.tokenOf(ctx)});
      });
      app.post('/submit', (ctx) async {
        return ctx.res?.json({'ok': true});
      });

      final client = FlintTestClient(app);

      final getRes = await client.get('/token');
      expect(getRes.statusCode, 200);
      final token = getRes.cookies['XSRF-TOKEN'];
      expect(token, isNotNull);

      final postRes = await client.post(
        '/submit',
        headers: {'x-csrf-token': token!},
      );
      expect(postRes.statusCode, 200);
      expect(postRes.json()['ok'], isTrue);

      client.clearCookies();
      final blockedRes = await client.post(
        '/submit',
        headers: {'x-csrf-token': token},
      );
      expect(blockedRes.statusCode, 403);
    });
  });

  group('Flint graceful shutdown', () {
    test('runs onShutdown hooks once and drains in-flight requests', () async {
      final app = Flint(autoConnectDb: false, enableSwaggerDocs: false);
      final started = Completer<void>();
      final release = Completer<void>();
      final events = <String>[];

      app.onShutdown(() => events.add('hook-1'));
      app.onShutdown(() async => events.add('hook-2'));

      app.get('/slow', (ctx) async {
        started.complete();
        await release.future;
        events.add('request-finished');
        return ctx.res?.send('done');
      });

      final client = FlintTestClient(app);
      final requestFuture = client.get('/slow');
      await started.future;

      final closeFuture = app.close(drainTimeout: const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Hooks must not run until the in-flight request drains.
      expect(events, isEmpty);

      release.complete();
      final res = await requestFuture;
      await closeFuture;

      expect(res.statusCode, 200);
      expect(res.body, 'done');
      expect(events, ['request-finished', 'hook-1', 'hook-2']);

      // Idempotent second close does not re-run hooks.
      await app.close();
      expect(events, ['request-finished', 'hook-1', 'hook-2']);
    });
  });
}

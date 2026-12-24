import 'dart:convert';
import 'dart:io';

import 'package:flint_dart/flint_dart.dart';
import 'package:test/test.dart';

import 'helpers/fakes.dart';

Context _makeContext({
  String method = 'GET',
  String path = '/api/test',
  Map<String, String> headers = const {},
}) {
  final fakeHeaders = FakeHttpHeaders();
  headers.forEach(fakeHeaders.set);
  final raw = FakeHttpRequest(
    method: method,
    uri: Uri.parse(path),
    headers: fakeHeaders,
  );
  final req = Request(raw);
  final res = Response(raw.response, request: req);
  return Context(req: req, res: res);
}

void main() {
  group('RateLimiterMiddleware (fixedWindow)', () {
    test('allows requests up to maxRequests and sets X-RateLimit headers',
        () async {
      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final limiter = RateLimiterMiddleware(
        maxRequests: 2,
        window: const Duration(minutes: 1),
        now: () => now,
      );

      var nextCalls = 0;
      final handler = limiter.handle((ctx) async {
        nextCalls += 1;
        return ctx.res?.send('ok');
      });

      final ctx1 = _makeContext(headers: {'x-forwarded-for': '203.0.113.10'});
      await handler(ctx1);
      final rawRes1 = ctx1.res!.raw as FakeHttpResponse;
      expect(rawRes1.statusCode, 200);
      expect(rawRes1.headers.value('X-RateLimit-Limit'), '2');
      expect(rawRes1.headers.value('X-RateLimit-Remaining'), '1');
      expect(rawRes1.headers.value('Retry-After'), isNull);

      final ctx2 = _makeContext(headers: {'x-forwarded-for': '203.0.113.10'});
      await handler(ctx2);
      final rawRes2 = ctx2.res!.raw as FakeHttpResponse;
      expect(rawRes2.statusCode, 200);
      expect(rawRes2.headers.value('X-RateLimit-Remaining'), '0');

      final ctx3 = _makeContext(headers: {'x-forwarded-for': '203.0.113.10'});
      await handler(ctx3);
      final rawRes3 = ctx3.res!.raw as FakeHttpResponse;
      expect(rawRes3.statusCode, 429);
      expect(rawRes3.headers.value('X-RateLimit-Remaining'), '0');
      expect(rawRes3.headers.value('Retry-After'), '60');
      final body =
          jsonDecode(rawRes3.buffer.toString()) as Map<String, dynamic>;
      expect(body['error'], 'too_many_requests');
      expect(body['retryAfter'], 60);
      expect(nextCalls, 2);

      // Advance past the 1-minute window: counter resets.
      now = now.add(const Duration(minutes: 1));
      final ctx4 = _makeContext(headers: {'x-forwarded-for': '203.0.113.10'});
      await handler(ctx4);
      final rawRes4 = ctx4.res!.raw as FakeHttpResponse;
      expect(rawRes4.statusCode, 200);
      expect(rawRes4.headers.value('X-RateLimit-Remaining'), '1');
      expect(nextCalls, 3);
    });

    test('isolates buckets using custom keyBuilder and prefix', () async {
      final sharedStore = MemoryRateLimitStore();
      final limiterA = RateLimiterMiddleware(
        maxRequests: 1,
        window: const Duration(minutes: 1),
        prefix: 'routeA:',
        keyBuilder: (ctx) => ctx.req.raw.headers.value('x-user-id') ?? 'anon',
        store: sharedStore,
      );
      final limiterB = RateLimiterMiddleware(
        maxRequests: 1,
        window: const Duration(minutes: 1),
        prefix: 'routeB:',
        keyBuilder: (ctx) => ctx.req.raw.headers.value('x-user-id') ?? 'anon',
        store: sharedStore,
      );

      final handlerA = limiterA.handle((ctx) async => ctx.res?.send('A'));
      final handlerB = limiterB.handle((ctx) async => ctx.res?.send('B'));

      final u1A = _makeContext(headers: {'x-user-id': 'user-1'});
      await handlerA(u1A);
      expect((u1A.res!.raw as FakeHttpResponse).statusCode, 200);

      // Same user on routeB has a separate bucket.
      final u1B = _makeContext(headers: {'x-user-id': 'user-1'});
      await handlerB(u1B);
      expect((u1B.res!.raw as FakeHttpResponse).statusCode, 200);

      // Different user on routeA has a separate bucket.
      final u2A = _makeContext(headers: {'x-user-id': 'user-2'});
      await handlerA(u2A);
      expect((u2A.res!.raw as FakeHttpResponse).statusCode, 200);

      // Second hit for user-1 on routeA is blocked.
      final u1A2 = _makeContext(headers: {'x-user-id': 'user-1'});
      await handlerA(u1A2);
      expect((u1A2.res!.raw as FakeHttpResponse).statusCode, 429);
    });

    test('respects skip predicate and custom onLimitExceeded', () async {
      final limiter = RateLimiterMiddleware(
        maxRequests: 1,
        window: const Duration(minutes: 1),
        skip: (ctx) => ctx.req.path == '/health',
        onLimitExceeded: (ctx, info) {
          return ctx.res?.send(
            'Slow down (${info.count}/${info.maxRequests})',
            status: HttpStatus.tooManyRequests,
          );
        },
      );

      final handler = limiter.handle((ctx) async => ctx.res?.send('ok'));

      for (var i = 0; i < 3; i++) {
        final healthCtx = _makeContext(path: '/health');
        await handler(healthCtx);
        expect((healthCtx.res!.raw as FakeHttpResponse).statusCode, 200);
        expect(
          (healthCtx.res!.raw as FakeHttpResponse)
              .headers
              .value('X-RateLimit-Limit'),
          isNull,
        );
      }

      final ctx1 = _makeContext(path: '/api/items');
      await handler(ctx1);
      expect((ctx1.res!.raw as FakeHttpResponse).statusCode, 200);

      final ctx2 = _makeContext(path: '/api/items');
      await handler(ctx2);
      final rawRes2 = ctx2.res!.raw as FakeHttpResponse;
      expect(rawRes2.statusCode, 429);
      expect(rawRes2.buffer.toString(), 'Slow down (2/1)');
    });

    test('tolerates WebSocket contexts where ctx.res is null', () async {
      final limiter = RateLimiterMiddleware(maxRequests: 1);
      var called = false;
      final handler = limiter.handle((ctx) async {
        called = true;
        return null;
      });

      final raw = FakeHttpRequest(method: 'GET', uri: Uri.parse('/ws'));
      await handler(Context(req: Request(raw)));
      expect(called, isTrue);
    });
  });

  group('RateLimiterMiddleware (slidingWindow)', () {
    test('evicts old hits continuously as time advances', () async {
      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final limiter = RateLimiterMiddleware.strict(
        maxRequests: 2,
        window: const Duration(seconds: 60),
        store: MemoryRateLimitStore(now: () => now),
      );
      final handler = limiter.handle((ctx) async => ctx.res?.send('ok'));

      // t=0s: hit 1
      final c1 = _makeContext(headers: {'x-forwarded-for': '198.51.100.1'});
      await handler(c1);
      expect((c1.res!.raw as FakeHttpResponse).statusCode, 200);

      // t=40s: hit 2
      now = now.add(const Duration(seconds: 40));
      final c2 = _makeContext(headers: {'x-forwarded-for': '198.51.100.1'});
      await handler(c2);
      expect((c2.res!.raw as FakeHttpResponse).statusCode, 200);

      // t=50s: hit 3 -> blocked (both t=0s and t=40s are within 60s)
      now = now.add(const Duration(seconds: 10));
      final c3 = _makeContext(headers: {'x-forwarded-for': '198.51.100.1'});
      await handler(c3);
      expect((c3.res!.raw as FakeHttpResponse).statusCode, 429);

      // t=61s: t=0s expired; only t=40s remains -> allowed
      now = now.add(const Duration(seconds: 11));
      final c4 = _makeContext(headers: {'x-forwarded-for': '198.51.100.1'});
      await handler(c4);
      expect((c4.res!.raw as FakeHttpResponse).statusCode, 200);
    });
  });

  group('CacheRateLimitStore & RedisRateLimitStore', () {
    test('CacheRateLimitStore tracks fixed window via CacheStore', () async {
      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final cache = MemoryCacheStore();
      final store = CacheRateLimitStore(cache, now: () => now);

      final e1 = await store.increment(
        'rl:ip1',
        maxRequests: 2,
        window: const Duration(seconds: 30),
        algorithm: RateLimitAlgorithm.fixedWindow,
      );
      expect(e1.count, 1);
      expect(e1.isExceeded, isFalse);

      final e2 = await store.increment(
        'rl:ip1',
        maxRequests: 2,
        window: const Duration(seconds: 30),
        algorithm: RateLimitAlgorithm.fixedWindow,
      );
      expect(e2.count, 2);
      expect(e2.isExceeded, isFalse);

      final e3 = await store.increment(
        'rl:ip1',
        maxRequests: 2,
        window: const Duration(seconds: 30),
        algorithm: RateLimitAlgorithm.fixedWindow,
      );
      expect(e3.count, 3);
      expect(e3.isExceeded, isTrue);

      await store.reset('rl:ip1');
      final e4 = await store.increment(
        'rl:ip1',
        maxRequests: 2,
        window: const Duration(seconds: 30),
        algorithm: RateLimitAlgorithm.fixedWindow,
      );
      expect(e4.count, 1);
    });

    test('RedisRateLimitStore issues INCR/PEXPIRE/PTTL/DEL commands', () async {
      final commands = <List<Object>>[];
      final counts = <String, int>{};
      final store = RedisRateLimitStore.withSender((cmd) async {
        commands.add(cmd);
        final op = cmd[0] as String;
        final key = cmd[1] as String;
        if (op == 'INCR') {
          final next = (counts[key] ?? 0) + 1;
          counts[key] = next;
          return next;
        }
        if (op == 'PEXPIRE') return 1;
        if (op == 'PTTL') return 45000;
        if (op == 'DEL') {
          counts.remove(key);
          return 1;
        }
        return null;
      });

      final e1 = await store.increment(
        'user:1',
        maxRequests: 2,
        window: const Duration(minutes: 1),
        algorithm: RateLimitAlgorithm.fixedWindow,
      );
      expect(e1.count, 1);
      expect(e1.remaining, 1);
      expect(commands[0], ['INCR', 'flint:rl:user:1']);
      expect(commands[1], ['PEXPIRE', 'flint:rl:user:1', 60000]);

      final e2 = await store.increment(
        'user:1',
        maxRequests: 2,
        window: const Duration(minutes: 1),
        algorithm: RateLimitAlgorithm.fixedWindow,
      );
      expect(e2.count, 2);
      expect(commands[2], ['INCR', 'flint:rl:user:1']);
      expect(commands[3], ['PTTL', 'flint:rl:user:1']);

      await store.reset('user:1');
      expect(commands.last, ['DEL', 'flint:rl:user:1']);
    });
  });
}

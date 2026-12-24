import 'dart:convert';
import 'dart:io';

import 'package:flint_dart/flint_dart.dart';
import 'package:test/test.dart';

import 'helpers/fakes.dart';

Context _makeContext({
  String method = 'GET',
  String path = '/form',
  Map<String, String> headers = const {},
  ContentType? contentType,
  String? body,
}) {
  final fakeHeaders = FakeHttpHeaders();
  headers.forEach(fakeHeaders.set);
  if (contentType != null) {
    fakeHeaders.contentType = contentType;
  }
  final raw = FakeHttpRequest(
    method: method,
    uri: Uri.parse(path),
    headers: fakeHeaders,
    bodyBytes: body == null ? const [] : utf8.encode(body),
  );
  final req = Request(raw);
  final res = Response(raw.response, request: req);
  return Context(req: req, res: res);
}

void main() {
  group('CsrfMiddleware', () {
    test('issues XSRF-TOKEN cookie on GET and exposes tokenOf(ctx)', () async {
      final csrf = CsrfMiddleware();
      String? capturedToken;

      final handler = csrf.handle((ctx) async {
        capturedToken = CsrfMiddleware.tokenOf(ctx);
        return ctx.res?.send('ok');
      });

      final ctx = _makeContext(method: 'GET');
      await handler(ctx);

      final rawRes = ctx.res!.raw as FakeHttpResponse;
      expect(rawRes.statusCode, 200);
      expect(capturedToken, isNotNull);
      expect(capturedToken, isNotEmpty);
      final setCookie = rawRes.headers.value('Set-Cookie');
      expect(setCookie, isNotNull);
      expect(setCookie, contains('XSRF-TOKEN=$capturedToken'));
      expect(setCookie, contains('SameSite=Lax'));
    });

    test('reuses existing XSRF-TOKEN cookie on GET without re-issuing',
        () async {
      final csrf = CsrfMiddleware();
      String? capturedToken;

      final handler = csrf.handle((ctx) async {
        capturedToken = CsrfMiddleware.tokenOf(ctx);
        return ctx.res?.send('ok');
      });

      final ctx = _makeContext(
        method: 'GET',
        headers: {'cookie': 'XSRF-TOKEN=existing-token-123'},
      );
      await handler(ctx);

      final rawRes = ctx.res!.raw as FakeHttpResponse;
      expect(rawRes.statusCode, 200);
      expect(capturedToken, 'existing-token-123');
      expect(rawRes.headers.value('Set-Cookie'), isNull);
    });

    test('rejects POST without cookie or token with 403', () async {
      final csrf = CsrfMiddleware();
      var called = false;
      final handler = csrf.handle((ctx) async {
        called = true;
        return ctx.res?.send('ok');
      });

      final ctx1 = _makeContext(method: 'POST');
      await handler(ctx1);
      final rawRes1 = ctx1.res!.raw as FakeHttpResponse;
      expect(rawRes1.statusCode, 403);
      expect(
        (jsonDecode(rawRes1.buffer.toString())
            as Map<String, dynamic>)['error'],
        'invalid_csrf_token',
      );
      expect(called, isFalse);

      final ctx2 = _makeContext(
        method: 'POST',
        headers: {
          'cookie': 'XSRF-TOKEN=valid-token',
          'x-csrf-token': 'wrong-token',
        },
      );
      await handler(ctx2);
      expect((ctx2.res!.raw as FakeHttpResponse).statusCode, 403);
      expect(called, isFalse);
    });

    test('allows POST with matching x-csrf-token or x-xsrf-token header',
        () async {
      final csrf = CsrfMiddleware();
      final handler = csrf.handle((ctx) async => ctx.res?.send('saved'));

      final ctxPrimary = _makeContext(
        method: 'POST',
        headers: {
          'cookie': 'XSRF-TOKEN=abc123token',
          'x-csrf-token': 'abc123token',
        },
      );
      await handler(ctxPrimary);
      expect((ctxPrimary.res!.raw as FakeHttpResponse).statusCode, 200);

      final ctxFallback = _makeContext(
        method: 'DELETE',
        headers: {
          'cookie': 'XSRF-TOKEN=abc123token',
          'x-xsrf-token': 'abc123token',
        },
      );
      await handler(ctxFallback);
      expect((ctxFallback.res!.raw as FakeHttpResponse).statusCode, 200);
    });

    test('allows POST with matching _csrf in form or JSON body', () async {
      final csrf = CsrfMiddleware();
      final handler = csrf.handle((ctx) async => ctx.res?.send('saved'));

      final formCtx = _makeContext(
        method: 'POST',
        headers: {'cookie': 'XSRF-TOKEN=form-token-99'},
        contentType: ContentType('application', 'x-www-form-urlencoded'),
        body: 'name=Alice&_csrf=form-token-99',
      );
      await handler(formCtx);
      expect((formCtx.res!.raw as FakeHttpResponse).statusCode, 200);

      final jsonCtx = _makeContext(
        method: 'PATCH',
        headers: {'cookie': 'XSRF-TOKEN=json-token-99'},
        contentType: ContentType('application', 'json'),
        body: '{"_csrf":"json-token-99"}',
      );
      await handler(jsonCtx);
      expect((jsonCtx.res!.raw as FakeHttpResponse).statusCode, 200);
    });

    test('respects skip predicate, custom onInvalidToken, and ctx.res == null',
        () async {
      final csrf = CsrfMiddleware(
        skip: (ctx) => ctx.req.path.startsWith('/webhooks/'),
        onInvalidToken: (ctx) => ctx.res?.send('CSRF blocked', status: 403),
      );
      final handler = csrf.handle((ctx) async => ctx.res?.send('ok'));

      final webhookCtx = _makeContext(method: 'POST', path: '/webhooks/stripe');
      await handler(webhookCtx);
      expect((webhookCtx.res!.raw as FakeHttpResponse).statusCode, 200);

      final badCtx = _makeContext(method: 'POST', path: '/profile');
      await handler(badCtx);
      final badRes = badCtx.res!.raw as FakeHttpResponse;
      expect(badRes.statusCode, 403);
      expect(badRes.buffer.toString(), 'CSRF blocked');

      var wsCalled = false;
      final wsHandler = csrf.handle((ctx) async {
        wsCalled = true;
        return null;
      });
      final wsReq = FakeHttpRequest(method: 'GET', uri: Uri.parse('/ws'));
      await wsHandler(Context(req: Request(wsReq)));
      expect(wsCalled, isTrue);
    });
  });
}

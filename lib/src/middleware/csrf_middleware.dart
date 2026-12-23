import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flint_dart/src/context.dart';
import 'package:flint_dart/src/response.dart';

import 'middleware.dart';

/// Holds the active CSRF token for the current [Context].
class CsrfToken {
  final String value;

  const CsrfToken(this.value);

  @override
  String toString() => value;
}

/// Double-submit cookie CSRF protection middleware for Flint.
///
/// On safe HTTP methods (`GET`, `HEAD`, `OPTIONS`, `TRACE`), ensures a CSRF
/// cookie is set and exposes the token via [tokenOf]. On state-changing
/// methods (`POST`, `PUT`, `PATCH`, `DELETE`, etc.), verifies that the
/// submitted token (via header or form/JSON field) matches the cookie using
/// constant-time comparison.
class CsrfMiddleware extends Middleware {
  /// Cookie name storing the CSRF token.
  final String cookieName;

  /// Primary request header checked for the submitted CSRF token.
  final String headerName;

  /// Additional fallback request headers checked when [headerName] is absent.
  final List<String> fallbackHeaders;

  /// Form / JSON body field name checked when no CSRF header is provided.
  final String formField;

  /// Number of random bytes generated for new tokens.
  final int tokenByteLength;

  /// Cookie `Path` attribute.
  final String cookiePath;

  /// Optional cookie `Domain` attribute.
  final String? cookieDomain;

  /// Whether the CSRF cookie sets `Secure`.
  final bool secureCookie;

  /// Whether the CSRF cookie sets `HttpOnly`.
  ///
  /// Defaults to `false` so browser SPAs can read the cookie and echo it in
  /// `X-CSRF-Token` / `X-XSRF-Token` headers.
  final bool httpOnlyCookie;

  /// Cookie `SameSite` policy (`'Lax'`, `'Strict'`, or `'None'`).
  final String sameSite;

  /// Optional cookie `Max-Age`.
  final Duration? maxAge;

  /// Uppercase HTTP methods treated as safe (no token validation required).
  final Set<String> safeMethods;

  /// Optional predicate to bypass CSRF protection (e.g. webhooks or API keys).
  final bool Function(Context ctx)? skip;

  /// Optional custom handler invoked when CSRF validation fails.
  final FutureOr<Response?> Function(Context ctx)? onInvalidToken;

  final Random _random;

  CsrfMiddleware({
    this.cookieName = 'XSRF-TOKEN',
    this.headerName = 'x-csrf-token',
    this.fallbackHeaders = const ['x-xsrf-token'],
    this.formField = '_csrf',
    this.tokenByteLength = 32,
    this.cookiePath = '/',
    this.cookieDomain,
    this.secureCookie = false,
    this.httpOnlyCookie = false,
    this.sameSite = 'Lax',
    this.maxAge,
    this.safeMethods = const {'GET', 'HEAD', 'OPTIONS', 'TRACE'},
    this.skip,
    this.onInvalidToken,
    Random? random,
  }) : _random = random ?? Random.secure() {
    if (tokenByteLength < 16) {
      throw ArgumentError.value(
        tokenByteLength,
        'tokenByteLength',
        'Must be at least 16 bytes.',
      );
    }
  }

  /// Returns the active CSRF token for [ctx], if available.
  static String? tokenOf(Context ctx, {String cookieName = 'XSRF-TOKEN'}) {
    return ctx.read<CsrfToken>()?.value ?? ctx.req.cookies[cookieName];
  }

  @override
  Handler handle(Handler next) {
    return (Context ctx) async {
      // Tolerate WebSocket upgrade/handler contexts where ctx.res == null.
      final res = ctx.res;
      if (res == null) {
        return await next(ctx);
      }

      if (skip != null && skip!(ctx)) {
        return await next(ctx);
      }

      final existingCookie = ctx.req.cookies[cookieName]?.trim();
      final method = ctx.req.method.toUpperCase();

      if (safeMethods.contains(method)) {
        final token = (existingCookie != null && existingCookie.isNotEmpty)
            ? existingCookie
            : _issueCookieToken(res);
        ctx.write<CsrfToken>(CsrfToken(token));
        return await next(ctx);
      }

      if (existingCookie == null || existingCookie.isEmpty) {
        return await _reject(ctx, res);
      }

      final submitted = await _extractSubmittedToken(ctx);
      if (submitted == null ||
          submitted.isEmpty ||
          !_constantTimeEquals(existingCookie, submitted)) {
        return await _reject(ctx, res);
      }

      ctx.write<CsrfToken>(CsrfToken(existingCookie));
      return await next(ctx);
    };
  }

  String _issueCookieToken(Response res) {
    final bytes = List<int>.generate(
      tokenByteLength,
      (_) => _random.nextInt(256),
      growable: false,
    );
    final token = base64UrlEncode(bytes).replaceAll('=', '');

    res.setCookie(
      cookieName,
      token,
      path: cookiePath,
      maxAge: maxAge?.inSeconds,
      httpOnly: httpOnlyCookie,
      secure: secureCookie,
      sameSite: sameSite,
    );
    return token;
  }

  Future<String?> _extractSubmittedToken(Context ctx) async {
    final headers = ctx.req.raw.headers;
    final primary = headers.value(headerName)?.trim();
    if (primary != null && primary.isNotEmpty) {
      return primary;
    }

    for (final fallback in fallbackHeaders) {
      final value = headers.value(fallback)?.trim();
      if (value != null && value.isNotEmpty) {
        return value;
      }
    }

    final mime = headers.contentType?.mimeType.toLowerCase() ?? '';
    try {
      if (mime == 'application/x-www-form-urlencoded') {
        final form = await ctx.req.form();
        final value = form[formField]?.trim();
        if (value != null && value.isNotEmpty) return value;
      } else if (mime == 'application/json' || mime.endsWith('+json')) {
        final jsonBody = await ctx.req.json();
        final value = jsonBody[formField]?.toString().trim();
        if (value != null && value.isNotEmpty) return value;
      }
    } catch (_) {
      return null;
    }

    return null;
  }

  Future<Response?> _reject(Context ctx, Response res) async {
    if (onInvalidToken != null) {
      return await onInvalidToken!(ctx);
    }

    res.status(HttpStatus.forbidden);
    return res.json({
      'error': 'invalid_csrf_token',
      'message': 'Invalid or missing CSRF token.',
    });
  }

  bool _constantTimeEquals(String a, String b) {
    final aBytes = utf8.encode(a);
    final bBytes = utf8.encode(b);
    if (aBytes.length != bBytes.length) return false;
    var diff = 0;
    for (var i = 0; i < aBytes.length; i++) {
      diff |= aBytes[i] ^ bBytes[i];
    }
    return diff == 0;
  }
}

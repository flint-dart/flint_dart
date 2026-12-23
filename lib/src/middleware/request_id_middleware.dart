import 'dart:math';

import 'package:flint_dart/src/context.dart';

import 'middleware.dart';

/// Holds the correlation request ID for the current [Context].
class RequestId {
  final String value;

  const RequestId(this.value);

  @override
  String toString() => value;
}

/// Assigns a correlation ID (`X-Request-Id`) to every request and response.
///
/// If [trustIncomingHeader] is `true` and the request carries [headerName],
/// that value is reused; otherwise a new random UUID v4 identifier is generated.
class RequestIdMiddleware extends Middleware {
  /// Incoming header name checked for an existing correlation ID.
  final String headerName;

  /// Outgoing response header name set when `ctx.res != null`.
  final String responseHeaderName;

  /// Whether to reuse an incoming [headerName] value from the client/proxy.
  final bool trustIncomingHeader;

  /// Optional custom ID generator. Defaults to a secure UUID v4 generator.
  final String Function()? idGenerator;

  final Random _random;

  RequestIdMiddleware({
    this.headerName = 'x-request-id',
    String? responseHeaderName,
    this.trustIncomingHeader = true,
    this.idGenerator,
    Random? random,
  })  : responseHeaderName = responseHeaderName ?? headerName,
        _random = random ?? Random.secure();

  /// Returns the correlation ID attached to [ctx], if any.
  static String? of(Context ctx) => ctx.read<RequestId>()?.value;

  @override
  Handler handle(Handler next) {
    return (Context ctx) async {
      String? id;
      if (trustIncomingHeader) {
        final incoming = ctx.req.raw.headers.value(headerName)?.trim();
        if (incoming != null && incoming.isNotEmpty && incoming.length <= 128) {
          id = incoming;
        }
      }

      id ??= idGenerator?.call() ?? _generateUuidV4();
      ctx.write<RequestId>(RequestId(id));

      final res = ctx.res;
      if (res != null) {
        res.raw.headers.set(responseHeaderName, id);
      }

      return await next(ctx);
    };
  }

  String _generateUuidV4() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant RFC 4122

    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    final h = bytes.map(hex).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20, 32)}';
  }
}

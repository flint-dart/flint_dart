import 'dart:convert';

import 'package:flint_dart/flint_dart.dart';

/// Request logging middleware supporting both plain-text and structured JSON
/// output, with automatic `requestId` correlation when [RequestIdMiddleware]
/// is active.
class LoggerMiddleware extends Middleware {
  /// When `true`, emits single-line JSON log records suitable for log
  /// aggregators.
  final bool structured;

  /// Optional predicate to skip logging for matching requests (e.g. `/health`).
  final bool Function(Context ctx)? skip;

  /// Optional callback to attach extra fields to structured logs.
  final Map<String, Object?> Function(Context ctx)? extraFields;

  /// Optional custom log sink. Defaults to `Log.info(..., tag: 'request')`.
  final void Function(String line)? sink;

  LoggerMiddleware({
    this.structured = false,
    this.skip,
    this.extraFields,
    this.sink,
  });

  @override
  Handler handle(Handler next) {
    return (ctx) async {
      if (skip != null && skip!(ctx)) {
        return await next(ctx);
      }

      final req = ctx.req;
      final stopwatch = Stopwatch()..start();

      try {
        return await next(ctx);
      } finally {
        stopwatch.stop();
        final statusCode = ctx.res?.statusCode;
        final requestId = ctx.requestId;

        if (structured) {
          final payload = <String, Object?>{
            'timestamp': DateTime.now().toUtc().toIso8601String(),
            'level': 'info',
            'tag': 'request',
            'method': req.method,
            'path': req.path,
            'status': statusCode ?? 'socket',
            'durationMs': stopwatch.elapsedMilliseconds,
            'ip': req.clientIpAddress,
            if (requestId != null) 'requestId': requestId,
            if (extraFields != null) ...extraFields!(ctx),
          };
          final line = jsonEncode(payload);
          if (sink != null) {
            sink!(line);
          } else {
            Log.info(line, tag: 'request');
          }
        } else {
          final status = statusCode?.toString() ?? 'socket';
          final reqIdPart = requestId != null ? ' requestId=$requestId' : '';
          final line = '${req.method} ${req.path} status=$status '
              'duration=${stopwatch.elapsedMilliseconds}ms '
              'ip=${req.clientIpAddress}$reqIdPart';
          if (sink != null) {
            sink!(line);
          } else {
            Log.info(line, tag: 'request');
          }
        }
      }
    };
  }
}

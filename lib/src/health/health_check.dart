import 'dart:async';
import 'dart:io';

import 'package:flint_dart/src/app.dart';
import 'package:flint_dart/src/cache/cache_manager.dart';
import 'package:flint_dart/src/context.dart';
import 'package:flint_dart/src/database/db.dart';
import 'package:flint_dart/src/storage/storage.dart';

/// Health status for an individual dependency or overall readiness check.
enum HealthStatus {
  ok('ok'),
  degraded('degraded'),
  down('down');

  final String value;
  const HealthStatus(this.value);
}

/// Result returned by a [HealthProbe].
class HealthCheckResult {
  final String name;
  final HealthStatus status;
  final int? latencyMs;
  final String? detail;

  const HealthCheckResult({
    required this.name,
    required this.status,
    this.latencyMs,
    this.detail,
  });

  const HealthCheckResult.ok(
    this.name, {
    this.latencyMs,
    this.detail,
  }) : status = HealthStatus.ok;

  const HealthCheckResult.down(
    this.name, {
    this.latencyMs,
    this.detail,
  }) : status = HealthStatus.down;

  Map<String, Object?> toJson() => {
        'status': status.value,
        if (latencyMs != null) 'latencyMs': latencyMs,
        if (detail != null) 'detail': detail,
      };
}

/// Probe callback used by [HealthCheck.readiness].
typedef HealthProbe = FutureOr<HealthCheckResult> Function(Context ctx);

/// Built-in liveness (`/health`) and readiness (`/ready`) helpers for Flint.
class HealthCheck {
  const HealthCheck._();

  /// Returns an inline liveness handler that responds `200 OK` immediately.
  static Handler liveness({String service = 'flint'}) {
    return (Context ctx) async {
      final res = ctx.res;
      if (res == null) return null;
      return res.json({
        'status': HealthStatus.ok.value,
        'service': service,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      });
    };
  }

  /// Returns an inline readiness handler that probes DB, cache/Redis, storage,
  /// and any [customChecks]. Responds `200` when all checks pass, or `503`
  /// when any check is [HealthStatus.down].
  static Handler readiness({
    bool checkDb = true,
    bool checkCache = true,
    bool checkStorage = true,
    Duration timeout = const Duration(seconds: 3),
    Future<void> Function()? dbPing,
    Future<bool> Function()? storagePing,
    Map<String, HealthProbe> customChecks = const {},
  }) {
    return (Context ctx) async {
      final res = ctx.res;
      if (res == null) return null;

      final results = <String, HealthCheckResult>{};

      if (checkDb) {
        results['database'] = await _runProbe(
          'database',
          timeout,
          () async {
            if (dbPing != null) {
              await dbPing();
              return const HealthCheckResult.ok('database');
            }
            if (!DB.isConnected) {
              return const HealthCheckResult.down(
                'database',
                detail: 'Database is not connected.',
              );
            }
            await DB.query('SELECT 1');
            return const HealthCheckResult.ok('database');
          },
        );
      }

      if (checkCache) {
        results['cache'] = await _runProbe(
          'cache',
          timeout,
          () async {
            final cache = ctx.read<CacheStore>();
            if (cache == null) {
              return const HealthCheckResult.down(
                'cache',
                detail: 'No CacheStore bound to request context.',
              );
            }
            const probeKey = '__flint_health_probe__';
            await cache.set(
              probeKey,
              '1',
              ttl: const Duration(seconds: 5),
            );
            final value = await cache.get(probeKey);
            if (value == null) {
              return const HealthCheckResult.down(
                'cache',
                detail: 'Cache read-back returned null.',
              );
            }
            return const HealthCheckResult.ok('cache');
          },
        );
      }

      if (checkStorage) {
        results['storage'] = await _runProbe(
          'storage',
          timeout,
          () async {
            if (storagePing != null) {
              await storagePing();
              return const HealthCheckResult.ok('storage');
            }
            await Storage.exists('__flint_health_probe__');
            return const HealthCheckResult.ok('storage');
          },
        );
      }

      for (final entry in customChecks.entries) {
        results[entry.key] = await _runProbe(
          entry.key,
          timeout,
          () => entry.value(ctx),
        );
      }

      final hasFailure =
          results.values.any((r) => r.status == HealthStatus.down);
      final hasDegraded =
          results.values.any((r) => r.status == HealthStatus.degraded);

      final overall = hasFailure
          ? HealthStatus.down
          : (hasDegraded ? HealthStatus.degraded : HealthStatus.ok);

      res.status(hasFailure ? HttpStatus.serviceUnavailable : HttpStatus.ok);
      return res.json({
        'status': overall.value,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
        'checks': {
          for (final entry in results.entries) entry.key: entry.value.toJson(),
        },
      });
    };
  }

  static Future<HealthCheckResult> _runProbe(
    String name,
    Duration timeout,
    FutureOr<HealthCheckResult> Function() probe,
  ) async {
    final sw = Stopwatch()..start();
    try {
      final result = await Future.sync(probe).timeout(timeout);
      sw.stop();
      return HealthCheckResult(
        name: result.name,
        status: result.status,
        latencyMs: result.latencyMs ?? sw.elapsedMilliseconds,
        detail: result.detail,
      );
    } on TimeoutException {
      sw.stop();
      return HealthCheckResult.down(
        name,
        latencyMs: sw.elapsedMilliseconds,
        detail: 'Timed out after ${timeout.inMilliseconds}ms.',
      );
    } catch (e) {
      sw.stop();
      return HealthCheckResult.down(
        name,
        latencyMs: sw.elapsedMilliseconds,
        detail: e.toString(),
      );
    }
  }
}

/// Inline health & readiness route registration helpers on [Flint].
extension FlintHealthExtension on Flint {
  /// Registers inline liveness (`GET`/`HEAD` [healthPath]) and readiness
  /// (`GET`/`HEAD` [readyPath]) endpoints on this [Flint] app.
  void healthCheck({
    String healthPath = '/health',
    String readyPath = '/ready',
    String service = 'flint',
    bool checkDb = true,
    bool checkCache = true,
    bool checkStorage = true,
    Duration timeout = const Duration(seconds: 3),
    Future<void> Function()? dbPing,
    Future<bool> Function()? storagePing,
    Map<String, HealthProbe> customChecks = const {},
  }) {
    final live = HealthCheck.liveness(service: service);
    final ready = HealthCheck.readiness(
      checkDb: checkDb,
      checkCache: checkCache,
      checkStorage: checkStorage,
      timeout: timeout,
      dbPing: dbPing,
      storagePing: storagePing,
      customChecks: customChecks,
    );

    get(healthPath, live);
    route('HEAD', healthPath, live);
    get(readyPath, ready);
    route('HEAD', readyPath, ready);
  }
}

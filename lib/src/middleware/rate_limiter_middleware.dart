import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flint_dart/src/cache/cache_manager.dart';
import 'package:flint_dart/src/cache/redis_cache.dart';
import 'package:flint_dart/src/context.dart';
import 'package:flint_dart/src/response.dart';

import 'middleware.dart';

/// Window counting strategy used by [RateLimiterMiddleware].
enum RateLimitAlgorithm {
  /// Counts requests in discrete fixed intervals starting from the first hit.
  fixedWindow,

  /// Approximates or tracks a rolling window to avoid boundary bursts.
  slidingWindow,
}

/// Snapshot of a client's current rate-limit state after an increment.
class RateLimitEntry {
  final int count;
  final int maxRequests;
  final DateTime resetAt;

  const RateLimitEntry({
    required this.count,
    required this.maxRequests,
    required this.resetAt,
  });

  /// Number of requests still allowed in the active window.
  int get remaining => math.max(0, maxRequests - count);

  /// Whether this request exceeded [maxRequests].
  bool get isExceeded => count > maxRequests;

  /// Time remaining until [resetAt], clamped to [Duration.zero].
  Duration retryAfter([DateTime? now]) {
    final diff = resetAt.difference(now ?? DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  /// Retry delay rounded up to whole seconds (minimum `1` when exceeded).
  int retryAfterSeconds([DateTime? now]) {
    final ms = retryAfter(now).inMilliseconds;
    if (ms <= 0) return isExceeded ? 1 : 0;
    return (ms / 1000).ceil();
  }
}

/// Backing store for [RateLimiterMiddleware].
abstract class RateLimitStore {
  Future<RateLimitEntry> increment(
    String key, {
    required int maxRequests,
    required Duration window,
    required RateLimitAlgorithm algorithm,
  });

  Future<void> reset(String key);
}

class _FixedBucket {
  int count;
  final DateTime resetAt;

  _FixedBucket(this.count, this.resetAt);
}

class _SlidingBucket {
  final Queue<DateTime> hits = Queue<DateTime>();
}

/// In-memory [RateLimitStore] with bounded capacity and lazy expiration.
class MemoryRateLimitStore implements RateLimitStore {
  final int maxEntries;
  final DateTime Function() _now;
  final Map<String, _FixedBucket> _fixed = {};
  final Map<String, _SlidingBucket> _sliding = {};

  MemoryRateLimitStore({
    this.maxEntries = 10000,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    if (maxEntries <= 0) {
      throw ArgumentError.value(maxEntries, 'maxEntries', 'Must be > 0.');
    }
  }

  @override
  Future<RateLimitEntry> increment(
    String key, {
    required int maxRequests,
    required Duration window,
    required RateLimitAlgorithm algorithm,
  }) async {
    final current = _now();

    if (algorithm == RateLimitAlgorithm.slidingWindow) {
      return _incrementSliding(key, current, maxRequests, window);
    }
    return _incrementFixed(key, current, maxRequests, window);
  }

  RateLimitEntry _incrementFixed(
    String key,
    DateTime current,
    int maxRequests,
    Duration window,
  ) {
    final existing = _fixed[key];
    if (existing == null || !current.isBefore(existing.resetAt)) {
      _evictFixedIfNeeded(current);
      final bucket = _FixedBucket(1, current.add(window));
      _fixed[key] = bucket;
      return RateLimitEntry(
        count: 1,
        maxRequests: maxRequests,
        resetAt: bucket.resetAt,
      );
    }

    existing.count += 1;
    return RateLimitEntry(
      count: existing.count,
      maxRequests: maxRequests,
      resetAt: existing.resetAt,
    );
  }

  RateLimitEntry _incrementSliding(
    String key,
    DateTime current,
    int maxRequests,
    Duration window,
  ) {
    var bucket = _sliding[key];
    if (bucket == null) {
      _evictSlidingIfNeeded(current, window);
      bucket = _SlidingBucket();
      _sliding[key] = bucket;
    }

    final cutoff = current.subtract(window);
    while (bucket.hits.isNotEmpty && !bucket.hits.first.isAfter(cutoff)) {
      bucket.hits.removeFirst();
    }

    if (bucket.hits.length >= maxRequests) {
      final resetAt = bucket.hits.first.add(window);
      return RateLimitEntry(
        count: maxRequests + 1,
        maxRequests: maxRequests,
        resetAt: resetAt,
      );
    }

    bucket.hits.addLast(current);
    final resetAt = bucket.hits.first.add(window);
    return RateLimitEntry(
      count: bucket.hits.length,
      maxRequests: maxRequests,
      resetAt: resetAt,
    );
  }

  void _evictFixedIfNeeded(DateTime current) {
    if (_fixed.length < maxEntries) return;
    _fixed.removeWhere((_, b) => !current.isBefore(b.resetAt));
    while (_fixed.length >= maxEntries && _fixed.isNotEmpty) {
      _fixed.remove(_fixed.keys.first);
    }
  }

  void _evictSlidingIfNeeded(DateTime current, Duration window) {
    if (_sliding.length < maxEntries) return;
    final cutoff = current.subtract(window);
    _sliding.removeWhere((_, b) {
      while (b.hits.isNotEmpty && !b.hits.first.isAfter(cutoff)) {
        b.hits.removeFirst();
      }
      return b.hits.isEmpty;
    });
    while (_sliding.length >= maxEntries && _sliding.isNotEmpty) {
      _sliding.remove(_sliding.keys.first);
    }
  }

  @override
  Future<void> reset(String key) async {
    _fixed.remove(key);
    _sliding.remove(key);
  }
}

/// [RateLimitStore] backed by any Flint [CacheStore] (e.g. [RedisCacheStore]).
class CacheRateLimitStore implements RateLimitStore {
  final CacheStore cache;
  final DateTime Function() _now;

  CacheRateLimitStore(
    this.cache, {
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  @override
  Future<RateLimitEntry> increment(
    String key, {
    required int maxRequests,
    required Duration window,
    required RateLimitAlgorithm algorithm,
  }) async {
    final current = _now();
    if (algorithm == RateLimitAlgorithm.slidingWindow) {
      return _incrementSlidingCounter(key, current, maxRequests, window);
    }
    return _incrementFixed(key, current, maxRequests, window);
  }

  Future<RateLimitEntry> _incrementFixed(
    String key,
    DateTime current,
    int maxRequests,
    Duration window,
  ) async {
    final raw = await cache.get(key);
    if (raw is Map) {
      final resetMs = (raw['resetAtMs'] as num?)?.toInt();
      final count = (raw['count'] as num?)?.toInt() ?? 0;
      if (resetMs != null) {
        final resetAt = DateTime.fromMillisecondsSinceEpoch(resetMs);
        if (current.isBefore(resetAt)) {
          final nextCount = count + 1;
          final remainingTtl = resetAt.difference(current);
          await cache.set(
            key,
            {'count': nextCount, 'resetAtMs': resetMs},
            ttl: remainingTtl > Duration.zero
                ? remainingTtl
                : const Duration(milliseconds: 1),
          );
          return RateLimitEntry(
            count: nextCount,
            maxRequests: maxRequests,
            resetAt: resetAt,
          );
        }
      }
    }

    final resetAt = current.add(window);
    await cache.set(
      key,
      {'count': 1, 'resetAtMs': resetAt.millisecondsSinceEpoch},
      ttl: window,
    );
    return RateLimitEntry(
      count: 1,
      maxRequests: maxRequests,
      resetAt: resetAt,
    );
  }

  /// Sliding-window counter approximation using the current and previous
  /// fixed-window buckets stored in [cache].
  Future<RateLimitEntry> _incrementSlidingCounter(
    String key,
    DateTime current,
    int maxRequests,
    Duration window,
  ) async {
    final windowMs = math.max(1, window.inMilliseconds);
    final nowMs = current.millisecondsSinceEpoch;
    final currentBucketId = nowMs ~/ windowMs;
    final bucketStartMs = currentBucketId * windowMs;
    final elapsedRatio = ((nowMs - bucketStartMs) / windowMs).clamp(0.0, 1.0);
    final prevWeight = 1.0 - elapsedRatio;

    final currKey = '$key:$currentBucketId';
    final prevKey = '$key:${currentBucketId - 1}';

    final currRaw = await cache.get(currKey);
    final prevRaw = await cache.get(prevKey);

    final currCount = ((currRaw as num?)?.toInt() ?? 0) + 1;
    final prevCount = (prevRaw as num?)?.toInt() ?? 0;

    final ttl = Duration(milliseconds: windowMs * 2);
    await cache.set(currKey, currCount, ttl: ttl);

    final effectiveCount = (prevCount * prevWeight + currCount).ceil();
    final resetAt =
        DateTime.fromMillisecondsSinceEpoch(bucketStartMs + windowMs);

    return RateLimitEntry(
      count: effectiveCount,
      maxRequests: maxRequests,
      resetAt: resetAt,
    );
  }

  @override
  Future<void> reset(String key) async {
    await cache.remove(key);
  }
}

/// Redis-native [RateLimitStore] using atomic `INCR` and `PEXPIRE` commands.
class RedisRateLimitStore implements RateLimitStore {
  final RedisCommandSender _send;
  final String prefix;
  final DateTime Function() _now;

  RedisRateLimitStore.withSender(
    RedisCommandSender sender, {
    this.prefix = 'flint:rl:',
    DateTime Function()? now,
  })  : _send = sender,
        _now = now ?? DateTime.now;

  @override
  Future<RateLimitEntry> increment(
    String key, {
    required int maxRequests,
    required Duration window,
    required RateLimitAlgorithm algorithm,
  }) async {
    final current = _now();
    final windowMs = math.max(1, window.inMilliseconds);

    if (algorithm == RateLimitAlgorithm.slidingWindow) {
      final nowMs = current.millisecondsSinceEpoch;
      final bucketId = nowMs ~/ windowMs;
      final bucketStartMs = bucketId * windowMs;
      final prevWeight =
          1.0 - ((nowMs - bucketStartMs) / windowMs).clamp(0.0, 1.0);

      final currKey = '$prefix$key:$bucketId';
      final prevKey = '$prefix$key:${bucketId - 1}';

      final currCount = _asInt(await _send(<Object>['INCR', currKey]));
      if (currCount == 1) {
        await _send(<Object>['PEXPIRE', currKey, windowMs * 2]);
      }

      final prevRaw = await _send(<Object>['GET', prevKey]);
      final prevCount = prevRaw == null ? 0 : _asInt(prevRaw);
      final effectiveCount = (prevCount * prevWeight + currCount).ceil();

      return RateLimitEntry(
        count: effectiveCount,
        maxRequests: maxRequests,
        resetAt: DateTime.fromMillisecondsSinceEpoch(bucketStartMs + windowMs),
      );
    }

    final redisKey = '$prefix$key';
    final count = _asInt(await _send(<Object>['INCR', redisKey]));
    int ttlMs;
    if (count == 1) {
      await _send(<Object>['PEXPIRE', redisKey, windowMs]);
      ttlMs = windowMs;
    } else {
      final pttl = _asInt(await _send(<Object>['PTTL', redisKey]));
      if (pttl <= 0) {
        await _send(<Object>['PEXPIRE', redisKey, windowMs]);
        ttlMs = windowMs;
      } else {
        ttlMs = pttl;
      }
    }

    return RateLimitEntry(
      count: count,
      maxRequests: maxRequests,
      resetAt: current.add(Duration(milliseconds: ttlMs)),
    );
  }

  @override
  Future<void> reset(String key) async {
    await _send(<Object>['DEL', '$prefix$key']);
  }

  int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}

/// General-purpose request rate-limiting middleware for Flint.
///
/// Works globally via `app.use(...)` or per-route / per-group via
/// `.useMiddleware(...)`.
class RateLimiterMiddleware extends Middleware {
  /// Maximum requests allowed within [window] for a single key.
  final int maxRequests;

  /// Time window for counting requests.
  final Duration window;

  /// Window counting strategy (`fixedWindow` or `slidingWindow`).
  final RateLimitAlgorithm algorithm;

  /// Key namespace prefix so multiple limiters do not collide.
  final String prefix;

  /// Builds the bucket key for a request. Defaults to `ctx.req.clientIpAddress`.
  final String Function(Context ctx)? keyBuilder;

  /// Optional predicate to bypass rate limiting for matching requests.
  final bool Function(Context ctx)? skip;

  /// Whether to emit `X-RateLimit-*` and `Retry-After` response headers.
  final bool includeHeaders;

  /// Custom response handler when [maxRequests] is exceeded.
  final FutureOr<Response?> Function(Context ctx, RateLimitEntry info)?
      onLimitExceeded;

  /// Explicit backing store. Defaults to an in-memory [MemoryRateLimitStore].
  final RateLimitStore store;

  /// When `true` and no explicit [store] was provided, attempts to use the
  /// request context's [CacheStore] if available.
  final bool useAppCache;

  final bool _hasExplicitStore;
  final DateTime Function() _now;

  RateLimiterMiddleware({
    this.maxRequests = 60,
    this.window = const Duration(minutes: 1),
    this.algorithm = RateLimitAlgorithm.fixedWindow,
    this.prefix = 'rl:',
    this.keyBuilder,
    this.skip,
    this.includeHeaders = true,
    this.onLimitExceeded,
    this.useAppCache = false,
    RateLimitStore? store,
    DateTime Function()? now,
  })  : _hasExplicitStore = store != null,
        _now = now ?? DateTime.now,
        store = store ?? MemoryRateLimitStore(now: now) {
    if (maxRequests <= 0) {
      throw ArgumentError.value(maxRequests, 'maxRequests', 'Must be > 0.');
    }
    if (window <= Duration.zero) {
      throw ArgumentError.value(
          window, 'window', 'Must be greater than Duration.zero.');
    }
  }

  /// Creates a per-minute rate limiter.
  factory RateLimiterMiddleware.perMinute(
    int maxRequests, {
    RateLimitAlgorithm algorithm = RateLimitAlgorithm.fixedWindow,
    String prefix = 'rl:min:',
    String Function(Context ctx)? keyBuilder,
    bool Function(Context ctx)? skip,
    bool includeHeaders = true,
    FutureOr<Response?> Function(Context ctx, RateLimitEntry info)?
        onLimitExceeded,
    bool useAppCache = false,
    RateLimitStore? store,
  }) {
    return RateLimiterMiddleware(
      maxRequests: maxRequests,
      window: const Duration(minutes: 1),
      algorithm: algorithm,
      prefix: prefix,
      keyBuilder: keyBuilder,
      skip: skip,
      includeHeaders: includeHeaders,
      onLimitExceeded: onLimitExceeded,
      useAppCache: useAppCache,
      store: store,
    );
  }

  /// Creates a per-hour rate limiter.
  factory RateLimiterMiddleware.perHour(
    int maxRequests, {
    RateLimitAlgorithm algorithm = RateLimitAlgorithm.fixedWindow,
    String prefix = 'rl:hr:',
    String Function(Context ctx)? keyBuilder,
    bool Function(Context ctx)? skip,
    bool includeHeaders = true,
    FutureOr<Response?> Function(Context ctx, RateLimitEntry info)?
        onLimitExceeded,
    bool useAppCache = false,
    RateLimitStore? store,
  }) {
    return RateLimiterMiddleware(
      maxRequests: maxRequests,
      window: const Duration(hours: 1),
      algorithm: algorithm,
      prefix: prefix,
      keyBuilder: keyBuilder,
      skip: skip,
      includeHeaders: includeHeaders,
      onLimitExceeded: onLimitExceeded,
      useAppCache: useAppCache,
      store: store,
    );
  }

  /// Creates a strict rate limiter suited for login, OTP, and auth endpoints.
  factory RateLimiterMiddleware.strict({
    int maxRequests = 5,
    Duration window = const Duration(minutes: 15),
    RateLimitAlgorithm algorithm = RateLimitAlgorithm.slidingWindow,
    String prefix = 'rl:strict:',
    String Function(Context ctx)? keyBuilder,
    bool Function(Context ctx)? skip,
    bool includeHeaders = true,
    FutureOr<Response?> Function(Context ctx, RateLimitEntry info)?
        onLimitExceeded,
    bool useAppCache = false,
    RateLimitStore? store,
  }) {
    return RateLimiterMiddleware(
      maxRequests: maxRequests,
      window: window,
      algorithm: algorithm,
      prefix: prefix,
      keyBuilder: keyBuilder,
      skip: skip,
      includeHeaders: includeHeaders,
      onLimitExceeded: onLimitExceeded,
      useAppCache: useAppCache,
      store: store,
    );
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

      final rawKey = keyBuilder?.call(ctx) ?? ctx.req.clientIpAddress;
      final bucketKey = '$prefix$rawKey';

      final activeStore = _resolveStore(ctx);
      final entry = await activeStore.increment(
        bucketKey,
        maxRequests: maxRequests,
        window: window,
        algorithm: algorithm,
      );

      if (includeHeaders) {
        final resetEpochSeconds =
            (entry.resetAt.millisecondsSinceEpoch / 1000).ceil();
        res.raw.headers.set('X-RateLimit-Limit', maxRequests.toString());
        res.raw.headers
            .set('X-RateLimit-Remaining', entry.remaining.toString());
        res.raw.headers.set('X-RateLimit-Reset', resetEpochSeconds.toString());
      }

      if (entry.isExceeded) {
        final retryAfterSeconds = entry.retryAfterSeconds(_now());
        if (includeHeaders) {
          res.raw.headers.set('Retry-After', retryAfterSeconds.toString());
        }

        if (onLimitExceeded != null) {
          return await onLimitExceeded!(ctx, entry);
        }

        res.status(429);
        return res.json({
          'error': 'too_many_requests',
          'message': 'Too many requests. Please try again later.',
          'retryAfter': retryAfterSeconds,
        });
      }

      return await next(ctx);
    };
  }

  RateLimitStore _resolveStore(Context ctx) {
    if (_hasExplicitStore || !useAppCache) {
      return store;
    }

    final cache = ctx.read<CacheStore>();
    if (cache != null && cache is! MemoryCacheStore) {
      return CacheRateLimitStore(cache, now: _now);
    }

    return store;
  }
}

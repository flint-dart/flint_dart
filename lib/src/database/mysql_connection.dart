// mysql_connection.dart
import 'dart:async';

import 'package:flint_dart/logs.dart';
import 'package:flint_dart/src/database/db.dart';
import 'package:flint_dart/src/database/db_transaction.dart';
import 'package:flint_dart/src/database/db_wrapper.dart';
import 'package:mysql_dart/mysql_dart.dart';

class MySqlConnectionWrapper implements DBWrapper {
  static final Object _queueBypassKey = Object();

  MySQLConnection? _conn;
  MySQLConnectionPool? _pool;
  bool _connected = false;
  String? _lastError;
  Future<void>? _reconnectFuture;
  Future<void> _queueTail = Future.value();
  Timer? _keepAliveTimer;

  // Persist config so dropped connections can be re-established automatically.
  String? _host;
  int? _port;
  String? _db;
  String? _user;
  String? _password;
  bool _isSecure = false;
  bool _allowPublicKeyRetrieval = true;
  int _timeoutSeconds = 30;
  int _keepAliveSeconds = 120;
  int _maxConnections = 10;

  MySQLPoolStatus? get poolStatus => _pool?.status();
  MySQLConnectionPool? get pool => _pool;

  Future<void> connect({
    required String host,
    required int port,
    required String db,
    required String user,
    required String password,
    bool isSecure = false,
    bool allowPublicKeyRetrieval = true,
    int timeoutSeconds = 30,
    int keepAliveSeconds = 120,
    int maxConnections = 10,
  }) async {
    _host = host;
    _port = port;
    _db = db;
    _user = user;
    _password = password;
    _isSecure = isSecure;
    _allowPublicKeyRetrieval = allowPublicKeyRetrieval;
    _timeoutSeconds = timeoutSeconds;
    _keepAliveSeconds = keepAliveSeconds;
    _maxConnections = maxConnections;

    _keepAliveTimer?.cancel();

    try {
      if (_maxConnections > 1) {
        await _openPool();
      } else {
        await _openConnection();
      }
      _connected = true;
      _lastError = null;
      _startKeepAliveTimer();
      Log.debug(
          '[DB] MySQL connected to $db@$host:$port (pool: $_maxConnections)');
    } catch (e) {
      _connected = false;
      _lastError = e.toString();
      rethrow;
    }
  }

  @override
  DBDriver get driver => DBDriver.mysql;

  @override
  bool get isConnected =>
      _connected && (_pool != null || (_conn?.connected ?? false));

  String? get lastError => _lastError;

  @override
  Future<dynamic> getLastInsertId(String tableName, String primaryKey) async {
    final result = await query("SELECT LAST_INSERT_ID() as id");
    if (result.isEmpty) return null;
    final id = result.first['id'];
    if (id is BigInt) return id.toInt();
    if (id is String) return int.tryParse(id) ?? id;
    return id;
  }

  @override
  Future<List<Map<String, dynamic>>> query(
    String sql, {
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  }) async {
    final (finalSql, finalParams) =
        _processParameters(sql, positionalParams, namedParams);

    if (_pool != null) {
      return _runWithReconnect(() async {
        final result = await _pool!.withConnection((conn) {
          return finalParams.isEmpty
              ? conn.execute(finalSql)
              : conn.execute(finalSql, finalParams);
        });
        return result.rows.map((r) => r.assoc()).toList();
      });
    }

    return _runQueued(() async {
      return _runWithReconnect(() async {
        final result = finalParams.isEmpty
            ? await _conn!.execute(finalSql)
            : await _conn!.execute(finalSql, finalParams);
        return result.rows.map((r) => r.assoc()).toList();
      });
    });
  }

  @override
  Future<void> execute(
    String sql, {
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  }) async {
    final (finalSql, finalParams) =
        _processParameters(sql, positionalParams, namedParams);

    if (_pool != null) {
      await _runWithReconnect(() async {
        await _pool!.withConnection((conn) {
          return finalParams.isEmpty
              ? conn.execute(finalSql)
              : conn.execute(finalSql, finalParams);
        });
      });
      return;
    }

    await _runQueued(() async {
      await _runWithReconnect(() async {
        if (finalParams.isEmpty) {
          await _conn!.execute(finalSql);
        } else {
          await _conn!.execute(finalSql, finalParams);
        }
      });
    });
  }

  /// Process parameters and convert named parameters to positional if needed
  (String, List<dynamic>) _processParameters(
    String sql,
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  ) {
    if (namedParams != null && namedParams.isNotEmpty) {
      final paramList = <dynamic>[];

      final processedSql = sql.replaceAllMapped(RegExp(r':(\w+)'), (match) {
        final paramName = match.group(1)!;
        if (!namedParams.containsKey(paramName)) {
          throw ArgumentError('Named parameter :$paramName not provided');
        }
        paramList.add(namedParams[paramName]);
        return '?';
      });

      return (processedSql, paramList);
    }

    return (sql, positionalParams ?? []);
  }

  /// Execute a batch of SQL commands
  Future<void> executeBatch(List<String> sqlCommands) async {
    if (_pool != null) {
      await _runWithReconnect(() async {
        await _pool!.withConnection((conn) async {
          for (final sql in sqlCommands) {
            await conn.execute(sql);
          }
        });
      });
      return;
    }

    await _runQueued(() async {
      for (final sql in sqlCommands) {
        await _runWithReconnect(() => _conn!.execute(sql));
      }
    });
  }

  /// Check if a table exists in the database
  Future<bool> tableExists(String tableName) async {
    if (!isConnected) {
      throw Exception('MySQL not connected. Last error: $_lastError');
    }

    try {
      final result = await query(
        'SELECT COUNT(*) as count FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = ?',
        positionalParams: [tableName],
      );

      final count = result.first['count'];
      if (count is int) return count > 0;
      if (count is String) return int.parse(count) > 0;
      if (count is BigInt) return count > BigInt.zero;
      return (count as num) > 0;
    } catch (e) {
      return false;
    }
  }

  /// Get database metadata
  Future<Map<String, dynamic>> getDatabaseInfo() async {
    if (!isConnected) {
      throw Exception('MySQL not connected. Last error: $_lastError');
    }

    try {
      final versionResult = await query('SELECT VERSION() as version');
      final databaseResult = await query('SELECT DATABASE() as database_name');

      return {
        'version': versionResult.first['version'],
        'database': databaseResult.first['database_name'],
        'connected': isConnected,
      };
    } catch (e) {
      _lastError = e.toString();
      rethrow;
    }
  }

  /// Start a transaction
  @override
  Future<void> beginTransaction() async {
    if (!isConnected) {
      throw Exception('MySQL not connected. Last error: $_lastError');
    }

    try {
      await execute('START TRANSACTION');
    } catch (e) {
      _lastError = e.toString();
      rethrow;
    }
  }

  /// Commit a transaction
  @override
  Future<void> commit() async {
    if (!isConnected) {
      throw Exception('MySQL not connected. Last error: $_lastError');
    }

    try {
      await execute('COMMIT');
    } catch (e) {
      _lastError = e.toString();
      rethrow;
    }
  }

  /// Rollback a transaction
  @override
  Future<void> rollback() async {
    if (!isConnected) {
      throw Exception('MySQL not connected. Last error: $_lastError');
    }

    try {
      await execute('ROLLBACK');
    } catch (e) {
      _lastError = e.toString();
      rethrow;
    }
  }

  /// Execute within a transaction
  Future<void> transaction(Future<void> Function() action) async {
    await runTransaction((_) => action());
  }

  Future<T> runTransaction<T>(
    Future<T> Function(DBTransaction transaction) action,
  ) {
    return runExclusive(() async {
      if (!isConnected) {
        throw Exception('MySQL not connected. Last error: $_lastError');
      }

      final pool = _pool;
      if (pool == null) {
        return _runTransactionOn(this, action);
      }

      return pool.withConnection((connection) {
        final executor = _PooledMySqlTransactionExecutor(connection);
        return _runTransactionOn(executor, action);
      });
    });
  }

  Future<T> _runTransactionOn<T>(
    DBWrapper executor,
    Future<T> Function(DBTransaction transaction) action,
  ) {
    return DB.scope(executor, () async {
      await executor.beginTransaction();
      try {
        final result = await action(DBTransaction(executor));
        await executor.commit();
        return result;
      } catch (e, stack) {
        await executor.rollback();
        Log.error('Transaction failed', error: e, stackTrace: stack);
        rethrow;
      }
    }, transactional: true);
  }

  @override
  Future<void> close() async {
    try {
      _keepAliveTimer?.cancel();
      if (_pool != null) {
        await _pool!.close();
        _pool = null;
        _connected = false;
      }
      await _runQueued(() async {
        await _conn?.close();
        _conn = null;
        _connected = false;
      });
      Log.debug('[DB] MySQL connection closed');
    } catch (e) {
      _lastError = e.toString();
      rethrow;
    }
  }

  /// Ping the database to check connection health
  Future<bool> ping() async {
    if (!_connected) return false;

    if (_pool != null) {
      try {
        await _pool!.withConnection((conn) => conn.execute('SELECT 1'));
        return true;
      } catch (e) {
        _connected = false;
        _lastError = e.toString();
        return false;
      }
    }

    return _runQueued(() async {
      try {
        if (!_connected) return false;
        if (_conn == null || !_conn!.connected) return false;
        await _conn!.execute('SELECT 1');
        return true;
      } catch (e) {
        _connected = false;
        _lastError = e.toString();
        return false;
      }
    });
  }

  Future<T> runExclusive<T>(Future<T> Function() operation) {
    return _runQueued(operation);
  }

  Future<T> _runQueued<T>(Future<T> Function() operation) {
    if (Zone.current[_queueBypassKey] == true) {
      return Future<T>.sync(operation);
    }

    final previous = _queueTail;
    final completer = Completer<void>();
    _queueTail = completer.future;

    return previous.catchError((_) {}).then((_) {
      return runZoned(
        () => Future<T>.sync(operation),
        zoneValues: {_queueBypassKey: true},
      );
    }).whenComplete(() {
      if (!completer.isCompleted) completer.complete();
    });
  }

  /// Reconnect if connection is lost
  Future<void> reconnect({
    required String host,
    required int port,
    required String db,
    required String user,
    required String password,
    bool isSecure = false,
    int timeoutSeconds = 30,
    int keepAliveSeconds = 120,
    int maxConnections = 10,
  }) async {
    _host = host;
    _port = port;
    _db = db;
    _user = user;
    _password = password;
    _isSecure = isSecure;
    _timeoutSeconds = timeoutSeconds;
    _keepAliveSeconds = keepAliveSeconds;
    _maxConnections = maxConnections;
    await _runQueued(_reconnect);
  }

  void _startKeepAliveTimer() {
    _keepAliveTimer?.cancel();
    if (_keepAliveSeconds <= 0) return;

    _keepAliveTimer = Timer.periodic(
      Duration(seconds: _keepAliveSeconds),
      (_) async {
        if (_reconnectFuture != null) return;

        if (!isConnected) {
          try {
            await _runQueued(_reconnect);
          } catch (_) {}
          return;
        }

        await ping();
      },
    );
  }

  Future<void> _openPool() async {
    _pool = MySQLConnectionPool(
      host: _host!,
      port: _port!,
      databaseName: _db!,
      userName: _user!,
      password: _password!,
      maxConnections: _maxConnections,
      secure: _isSecure,
      allowPublicKeyRetrieval: _allowPublicKeyRetrieval,
      timeoutMs: _timeoutSeconds * 1000,
    );

    // Warm up one connection to verify credentials and connectivity
    await _pool!.withConnection((conn) => conn.execute('SELECT 1'));
  }

  Future<void> _openConnection() async {
    _conn = await MySQLConnection.createConnection(
      host: _host!,
      port: _port!,
      databaseName: _db!,
      userName: _user!,
      password: _password!,
      secure: _isSecure,
      allowPublicKeyRetrieval: _allowPublicKeyRetrieval,
    );

    await _conn!.connect(timeoutMs: _timeoutSeconds * 1000);
  }

  Future<void> _ensureConnected() async {
    if (isConnected) return;
    await _reconnect();
  }

  Future<void> _reconnect() {
    final existing = _reconnectFuture;
    if (existing != null) return existing;

    final future = () async {
      if (_host == null ||
          _port == null ||
          _db == null ||
          _user == null ||
          _password == null) {
        throw Exception(
            'MySQL reconnect failed: connection config is missing.');
      }

      if (_maxConnections > 1) {
        await _pool?.close();
        _pool = null;
        await _openPool();
      } else {
        await _conn?.close();
        _conn = null;
        await _openConnection();
      }

      _connected = true;
      _lastError = null;
      _startKeepAliveTimer();
      Log.debug('[DB] MySQL reconnected to $_db@$_host:$_port');
    }();

    _reconnectFuture = future.whenComplete(() => _reconnectFuture = null);
    return _reconnectFuture!;
  }

  Future<T> _runWithReconnect<T>(Future<T> Function() operation) async {
    await _ensureConnected();

    try {
      final result = await operation();
      _connected = true;
      _lastError = null;
      return result;
    } catch (e) {
      _connected = isConnected;
      _lastError = e.toString();

      if (!_shouldReconnectOnError(e)) {
        Log.debug('', error: e);
        rethrow;
      }

      try {
        await _reconnect();
        final retried = await operation();
        _connected = true;
        _lastError = null;
        return retried;
      } catch (retryError) {
        _connected = isConnected;
        _lastError = retryError.toString();
        Log.debug('', error: retryError);
        rethrow;
      }
    }
  }

  bool _shouldReconnectOnError(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('connection closed') ||
        msg.contains('server has gone away') ||
        msg.contains('lost connection') ||
        msg.contains('broken pipe') ||
        msg.contains('eof') ||
        msg.contains('can not prepare stmt');
  }
}

class _PooledMySqlTransactionExecutor implements DBWrapper {
  _PooledMySqlTransactionExecutor(this._connection);

  final MySQLConnection _connection;

  @override
  DBDriver get driver => DBDriver.mysql;

  @override
  bool get isConnected => _connection.connected;

  @override
  Future<void> beginTransaction() => execute('START TRANSACTION');

  @override
  Future<void> commit() => execute('COMMIT');

  @override
  Future<void> rollback() => execute('ROLLBACK');

  @override
  Future<List<Map<String, dynamic>>> query(
    String sql, {
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  }) async {
    final (normalizedSql, params) = _processParameters(
      sql,
      positionalParams,
      namedParams,
    );
    final result = params.isEmpty
        ? await _connection.execute(normalizedSql)
        : await _connection.execute(normalizedSql, params);
    return result.rows.map((row) => row.assoc()).toList();
  }

  @override
  Future<void> execute(
    String sql, {
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  }) async {
    final (normalizedSql, params) = _processParameters(
      sql,
      positionalParams,
      namedParams,
    );
    if (params.isEmpty) {
      await _connection.execute(normalizedSql);
    } else {
      await _connection.execute(normalizedSql, params);
    }
  }

  @override
  Future<dynamic> getLastInsertId(String tableName, String primaryKey) async {
    final rows = await query('SELECT LAST_INSERT_ID() AS id');
    if (rows.isEmpty) return null;
    final id = rows.first['id'];
    if (id is BigInt) return id.toInt();
    if (id is String) return int.tryParse(id) ?? id;
    return id;
  }

  (String, List<dynamic>) _processParameters(
    String sql,
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  ) {
    if (namedParams != null && namedParams.isNotEmpty) {
      final params = <dynamic>[];
      final normalizedSql = sql.replaceAllMapped(RegExp(r':(\w+)'), (match) {
        final name = match.group(1)!;
        if (!namedParams.containsKey(name)) {
          throw ArgumentError('Named parameter :$name not provided');
        }
        params.add(namedParams[name]);
        return '?';
      });
      return (normalizedSql, params);
    }

    return (sql, positionalParams ?? const []);
  }

  @override
  Future<void> close() async {}
}

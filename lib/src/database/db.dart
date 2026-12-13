import 'dart:async';
import 'package:flint_dart/logs.dart';
import 'package:flint_dart/src/database/db_transaction.dart';
import 'package:flint_dart/src/database/db_driver.dart';
import 'package:flint_dart/src/database/db_wrapper.dart';
import 'package:flint_dart/src/env_parser.dart';
import 'mysql_connection.dart';
import 'pg_connection.dart';
import 'dart:convert';

export 'db_driver.dart';

/// Database manager for Flint Dart
///
/// - Automatically connects on first use (lazy init).
/// - Reads connection info from `.env`
///   (`DB_CONNECTION`, `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`, `DB_SECURE`).
/// - Supports MySQL & PostgreSQL with query normalization.
/// - Provides retry logic if the database is not reachable.
///
/// Example:
/// ```dart
/// final users = await DB.query("SELECT * FROM users WHERE id = ?", positionalParams: [1]);
/// final lastId = await DB.getLastInsertId("users", "id");
/// ```
class DB {
  static const Symbol _zoneKey = #flint_active_db;
  static const Symbol _transactionZoneKey = #flint_active_transaction;

  static DBDriver? _driver;
  static MySqlConnectionWrapper? _mysql;
  static PgConnectionWrapper? _pg;
  static bool _isConnected = false;
  static bool _isConnecting = false;
  static bool _lazyAutoConnectEnabled = true;

  /// Named connection pool cache for multi-tenant and multi-database support.
  static final Map<String, DBWrapper> _connections = {};

  /// Returns the database connection scoped to the current asynchronous Zone (if any).
  static DBWrapper? get scopedConnection =>
      Zone.current[_zoneKey] as DBWrapper?;
  static bool get isInTransaction => Zone.current[_transactionZoneKey] == true;

  /// Enable/disable implicit lazy auto-connect on first DB usage.
  ///
  /// When disabled, callers must establish a connection explicitly via
  /// [connect] or use a scoped connection before calling query/execute helpers.
  static void setLazyAutoConnect(bool enabled) {
    _lazyAutoConnectEnabled = enabled;
  }

  /// Connect to a named database (e.g. for a tenant) and cache the connection.
  ///
  /// If an active connection with [name] is already open, it is reused.
  static Future<DBWrapper> connectNamed(
    String name, {
    required String database,
    String? host,
    int? port,
    String? username,
    String? password,
    bool? isSecure,
    bool? allowPublicKeyRetrieval,
    DBDriver? driver,
  }) async {
    final existing = _connections[name];
    if (existing != null && existing.isConnected) {
      return existing;
    }

    final effectiveDriver = driver ??
        (FlintEnv.get('DB_CONNECTION', 'mysql') == 'postgres'
            ? DBDriver.postgres
            : DBDriver.mysql);

    final DBWrapper wrapper;
    if (effectiveDriver == DBDriver.postgres) {
      final pg = PgConnectionWrapper();
      await pg.connect(
        host: host ?? FlintEnv.get('DB_HOST', 'localhost'),
        port: port ?? FlintEnv.getInt('DB_PORT', 5432),
        database: database,
        username: username ?? FlintEnv.get('DB_USER', 'postgres'),
        password: password ?? FlintEnv.get('DB_PASSWORD', ''),
      );
      wrapper = pg;
    } else {
      final mysql = MySqlConnectionWrapper();
      await mysql.connect(
        host: host ?? FlintEnv.get('DB_HOST', 'localhost'),
        port: port ?? FlintEnv.getInt('DB_PORT', 3306),
        db: database,
        user: username ?? FlintEnv.get('DB_USER', 'root'),
        password: password ?? FlintEnv.get('DB_PASSWORD', ''),
        isSecure: isSecure ?? FlintEnv.getBool('DB_SECURE', false),
        allowPublicKeyRetrieval: allowPublicKeyRetrieval ??
            FlintEnv.getBool('DB_ALLOW_PUBLIC_KEY_RETRIEVAL', true),
        maxConnections: FlintEnv.getInt(
            'DB_POOL_SIZE', FlintEnv.getInt('DB_MAX_CONNECTIONS', 10)),
      );
      wrapper = mysql;
    }

    _connections[name] = wrapper;
    return wrapper;
  }

  /// Retrieve a named connection from the registry, or the currently scoped/active connection.
  static DBWrapper? connection([String? name]) {
    if (name == null || name.isEmpty || name == 'default') {
      return scopedConnection ?? (isConnected ? instance : null);
    }
    return _connections[name];
  }

  /// Run an action within the scope of a specific database connection.
  ///
  /// Any query, model method, or transaction executed within [action] will
  /// automatically route to [connection] without mutating global state.
  static Future<T> scope<T>(
    DBWrapper connection,
    FutureOr<T> Function() action, {
    bool transactional = false,
  }) {
    final inheritTransaction =
        identical(scopedConnection, connection) && isInTransaction;
    return runZoned(
      () async => await action(),
      zoneValues: {
        _zoneKey: connection,
        _transactionZoneKey: transactional || inheritTransaction,
      },
    );
  }

  /// Close a specific named connection from the registry.
  static Future<void> closeNamed(String name) async {
    final conn = _connections.remove(name);
    if (conn != null) {
      await conn.close();
    }
  }

  /// Close all named connections and the default connection.
  static Future<void> closeAll() async {
    for (final conn in _connections.values) {
      await conn.close();
    }
    _connections.clear();
    await close();
  }

  /// Ensure the database is connected before running any command.
  static Future<void> _ensureConnected() async {
    if (scopedConnection != null) {
      if (!scopedConnection!.isConnected) {
        throw Exception(
            "Scoped database connection is closed or not connected.");
      }
      return;
    }

    if (isConnected) return;
    _isConnected = false;
    if (!_lazyAutoConnectEnabled) {
      throw Exception(
        'Database is not connected and lazy auto-connect is disabled. '
        'Set autoConnectDb: true or call DB.connect(...) manually with try/catch.',
      );
    }
    if (_isConnecting) {
      // Wait if another call is already connecting
      while (_isConnecting) {
        await Future.delayed(const Duration(milliseconds: 200));
      }
      return;
    }
    _isConnecting = true;
    try {
      await tryAutoConnect();
    } finally {
      _isConnecting = false;
    }
  }

  /// Connect to the database using environment variables.
  static Future<void> autoConnect() async {
    final driver = FlintEnv.get('DB_CONNECTION', 'mysql');

    if (driver == 'postgres') {
      _driver = DBDriver.postgres;
      _pg = PgConnectionWrapper();
      await _pg!.connect(
        host: FlintEnv.get('DB_HOST', 'localhost'),
        port: FlintEnv.getInt('DB_PORT', 5432),
        database: FlintEnv.get('DB_NAME', 'postgres'),
        username: FlintEnv.get('DB_USER', 'postgres'),
        password: FlintEnv.get('DB_PASSWORD', ''),
      );
    } else {
      _driver = DBDriver.mysql;
      _mysql = MySqlConnectionWrapper();
      await _mysql!.connect(
        host: FlintEnv.get('DB_HOST', 'localhost'),
        port: FlintEnv.getInt('DB_PORT', 3306),
        db: FlintEnv.get('DB_NAME', ''),
        user: FlintEnv.get('DB_USER', 'root'),
        isSecure: FlintEnv.getBool("DB_SECURE", false),
        password: FlintEnv.get('DB_PASSWORD', ''),
        allowPublicKeyRetrieval:
            FlintEnv.getBool('DB_ALLOW_PUBLIC_KEY_RETRIEVAL', true),
        maxConnections: FlintEnv.getInt(
            'DB_POOL_SIZE', FlintEnv.getInt('DB_MAX_CONNECTIONS', 10)),
      );
    }
    _isConnected = true;
  }

  /// Manual connect for dynamic tenant switching.
  static Future<void> connect({
    required String database,
    String? host,
    int? port,
    String? username,
    String? password,
    bool? isSecure,
    bool? allowPublicKeyRetrieval,
  }) async {
    _isConnected = false;

    final driver = FlintEnv.get('DB_CONNECTION', 'mysql');

    if (driver == 'postgres') {
      _driver = DBDriver.postgres;
      _pg = PgConnectionWrapper();
      await _pg!.connect(
        host: host ?? FlintEnv.get('DB_HOST', 'localhost'),
        port: port ?? FlintEnv.getInt('DB_PORT', 5432),
        database: database,
        username: username ?? FlintEnv.get('DB_USER', 'postgres'),
        password: password ?? FlintEnv.get('DB_PASSWORD', ''),
      );
    } else {
      _driver = DBDriver.mysql;
      _mysql = MySqlConnectionWrapper();
      await _mysql!.connect(
        host: host ?? FlintEnv.get('DB_HOST', 'localhost'),
        port: port ?? FlintEnv.getInt('DB_PORT', 3306),
        db: database,
        user: username ?? FlintEnv.get('DB_USER', 'root'),
        password: password ?? FlintEnv.get('DB_PASSWORD', ''),
        isSecure: isSecure ?? FlintEnv.getBool('DB_SECURE', false),
        allowPublicKeyRetrieval: allowPublicKeyRetrieval ??
            FlintEnv.getBool('DB_ALLOW_PUBLIC_KEY_RETRIEVAL', true),
        maxConnections: FlintEnv.getInt(
            'DB_POOL_SIZE', FlintEnv.getInt('DB_MAX_CONNECTIONS', 10)),
      );
    }

    _isConnected = true;
  }

  /// Attempt auto-connect with retries.
  static Future<void> tryAutoConnect({
    int retries = 5,
    int delaySeconds = 3,
  }) async {
    for (int i = 1; i <= retries; i++) {
      try {
        await autoConnect();
        return;
      } catch (e) {
        if (i == retries) {
          throw Exception(
            "❌ Could not connect to DB after $retries attempts: $e",
          );
        }
        await Future.delayed(Duration(seconds: delaySeconds));
      }
    }
  }

  static void overrideConnection(DBWrapper connection) {
    _mysql = connection is MySqlConnectionWrapper ? connection : null;
    _pg = connection is PgConnectionWrapper ? connection : null;
    if (_mysql != null) {
      _driver = DBDriver.mysql;
    } else if (_pg != null) {
      _driver = DBDriver.postgres;
    }
    _isConnected = true;
  }

  /// Returns whether the database is currently connected.
  static bool get isConnected {
    final scoped = scopedConnection;
    if (scoped != null) return scoped.isConnected;
    return _isConnected &&
        (_mysql?.isConnected == true || _pg?.isConnected == true);
  }

  /// Current driver in use.
  static DBDriver get driver {
    final scoped = scopedConnection;
    if (scoped != null) return scoped.driver;
    _ensureConnected();
    if (_driver == null) {
      throw Exception("Database not initialized.");
    }
    return _driver!;
  }

  static MySqlConnectionWrapper get mysql {
    final scoped = scopedConnection;
    if (scoped is MySqlConnectionWrapper && scoped.isConnected) {
      return scoped;
    }
    _ensureConnected();
    if (_mysql == null || !_mysql!.isConnected) {
      throw Exception("MySQL not connected or connection lost.");
    }
    return _mysql!;
  }

  static PgConnectionWrapper get pg {
    final scoped = scopedConnection;
    if (scoped is PgConnectionWrapper && scoped.isConnected) {
      return scoped;
    }
    if (_pg == null || !_pg!.isConnected) {
      throw Exception("PostgreSQL not connected or connection lost.");
    }
    return _pg!;
  }

  /// Returns the active connection (MySQL or PostgreSQL).
  static DBWrapper get instance {
    final scoped = scopedConnection;
    if (scoped != null) return scoped;
    _ensureConnected();
    if (_driver == null) {
      throw Exception("Database not initialized.");
    }
    return _driver == DBDriver.mysql ? _mysql! : _pg!;
  }

  /// Normalize SQL and parameters for the active driver.
  static (String, List<dynamic>) normalizeQuery(
    String sql, {
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  }) {
    _ensureConnected();
    if (driver == DBDriver.mysql) {
      return _normalizeMySQL(sql, positionalParams, namedParams);
    } else {
      return _normalizePostgreSQL(sql, positionalParams, namedParams);
    }
  }

  static (String, List<dynamic>) _normalizeMySQL(
    String sql,
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  ) {
    if (namedParams != null && namedParams.isNotEmpty) {
      final paramList = <dynamic>[];
      final normalizedSql = sql.replaceAllMapped(RegExp(r':(\w+)'), (match) {
        final paramName = match.group(1)!;
        if (!namedParams.containsKey(paramName)) {
          throw ArgumentError("Named parameter :$paramName not provided");
        }
        paramList.add(
          _normalizeValueForDb(namedParams[paramName]),
        ); // ✅ normalize
        return '?';
      });
      return (normalizedSql, paramList);
    } else {
      final params = (positionalParams ?? [])
          .map(_normalizeValueForDb)
          .toList(); // ✅ normalize

      return (sql, params);
    }
  }

  static (String, List<dynamic>) _normalizePostgreSQL(
    String sql,
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  ) {
    if (namedParams != null && namedParams.isNotEmpty) {
      // Convert named parameters to $1, $2, ...
      final paramList = <dynamic>[];
      var paramIndex = 1;

      final normalizedSql = sql.replaceAllMapped(RegExp(r':(\w+)'), (match) {
        final paramName = match.group(1)!;
        if (!namedParams.containsKey(paramName)) {
          throw ArgumentError("Named parameter :$paramName not provided");
        }
        paramList.add(
          _normalizeValueForDb(namedParams[paramName]),
        ); // ✅ normalize
        return '\$${paramIndex++}';
      });

      return (normalizedSql, paramList);
    } else {
      // Convert ? to $1, $2, ...
      var paramIndex = 1;
      final normalizedSql = sql.replaceAllMapped(
        RegExp(r'\?'),
        (_) => '\$${paramIndex++}',
      );
      final params =
          (positionalParams ?? []).map(_normalizeValueForDb).toList(); // ✅ norm
      return (normalizedSql, params);
    }
  }

  /// Execute a query with parameters.
  static Future<List<Map<String, dynamic>>> query(
    String sql, {
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  }) async {
    await _ensureConnected();

    final (normalizedSql, params) = normalizeQuery(
      sql,
      positionalParams: positionalParams,
      namedParams: namedParams,
    );

    return await instance.query(normalizedSql, positionalParams: params);
  }

  /// Execute a command (INSERT, UPDATE, DELETE).
  static Future<void> execute(
    String sql, {
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  }) async {
    await _ensureConnected();

    final (normalizedSql, params) = normalizeQuery(
      sql,
      positionalParams: positionalParams,
      namedParams: namedParams,
    );

    return await instance.execute(normalizedSql, positionalParams: params);
  }

  /// Get the last inserted ID (DB-specific).
  static Future<dynamic> getLastInsertId(
    String tableName,
    String primaryKey,
  ) async {
    await _ensureConnected();

    if (driver == DBDriver.postgres) {
      final result = await query("SELECT lastval() as id");
      return _convertDatabaseId(result.first['id']);
    } else {
      final result = await query("SELECT LAST_INSERT_ID() as id");
      return _convertDatabaseId(result.first['id']);
    }
  }

  static Future<T> transaction<T>(
    Future<T> Function(DBTransaction trx) callback,
  ) async {
    await _ensureConnected();
    final connection = instance;

    if (isInTransaction) {
      return callback(DBTransaction(connection));
    }

    if (connection is MySqlConnectionWrapper) {
      return connection.runTransaction(callback);
    }

    await connection.beginTransaction();

    try {
      final trx = DBTransaction(connection);
      final result = await callback(trx);

      await connection.commit();
      return result;
    } catch (e, stack) {
      await connection.rollback();
      Log.error('❌ Transaction failed', error: e, stackTrace: stack);
      rethrow;
    }
  }

  static dynamic _convertDatabaseId(dynamic id) {
    if (id is String) return int.tryParse(id) ?? id;
    if (id is BigInt) return id.toInt();
    return id;
  }

  /// Check if a table exists.
  /// Check if a table exists.
  static Future<bool> tableExists(String tableName) async {
    await _ensureConnected();

    try {
      final String sql;
      final Map<String, dynamic> params = {'table': tableName};

      if (driver == DBDriver.postgres) {
        sql = '''
        SELECT COUNT(*) > 0 AS exists
        FROM information_schema.tables
        WHERE table_schema = 'public'
        AND table_name = :table
      ''';
      } else {
        sql = '''
        SELECT COUNT(*) > 0 AS `exists_flag`
        FROM information_schema.tables
        WHERE table_schema = DATABASE()
        AND table_name = ?
      ''';
      }

      final result = await query(
        sql,
        positionalParams: driver == DBDriver.mysql ? [tableName] : null,
        namedParams: driver == DBDriver.postgres ? params : null,
      );

      final exists = result.first['exists'] ?? result.first['exists_flag'];
      if (exists is bool) return exists;
      if (exists is int) return exists > 0;
      if (exists is BigInt) return exists > BigInt.zero;
      if (exists is String) {
        return exists == '1' || exists.toLowerCase() == 'true';
      }
      return false;
    } catch (e) {
      Log.debug('⚠️ tableExists() failed: $e');
      return false;
    }
  }

  /// Build a LIMIT/OFFSET clause.
  static String buildLimitClause(int limit, [int? offset]) {
    if (driver == DBDriver.postgres) {
      return offset != null ? 'LIMIT $limit OFFSET $offset' : 'LIMIT $limit';
    } else {
      return offset != null ? 'LIMIT $offset, $limit' : 'LIMIT $limit';
    }
  }

  static Future<bool> columnExists(String tableName, String columnName) async {
    if (driver == DBDriver.mysql) {
      final results = await query(
        '''
        SELECT COLUMN_NAME 
        FROM INFORMATION_SCHEMA.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() 
          AND TABLE_NAME = ?
          AND COLUMN_NAME = ?;
      ''',
        positionalParams: [tableName, columnName],
      );

      return results.isNotEmpty;
    } else if (driver == DBDriver.postgres) {
      final results = await query(
        '''
        SELECT column_name
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = @table
          AND column_name = @column;
      ''',
        namedParams: {'table': tableName, 'column': columnName},
      );

      return results.isNotEmpty;
    } else {
      throw Exception('Unsupported DB driver');
    }
  }

  /// Close active connection.
  static Future<void> close() async {
    await _mysql?.close();
    await _pg?.close();
    _driver = null;
    _isConnected = false;
    _mysql = null;
    _pg = null;
  }

  // Helper to check if string looks like a DateTime
  static bool looksLikeDateTime(String value) {
    return RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(value);
  }

  /// Convert Dart types to DB-compatible types.
  /// This function now automatically handles:
  /// - List → JSON string
  /// - Map → JSON string
  /// - Object with toJson() → JSON string
  /// - Object with toMap() → JSON string
  /// - DateTime → ISO8601
  /// - bool → 1/0 for MySQL
  static dynamic _normalizeValueForDb(dynamic value) {
    // Null stays null
    if (value == null) return null;

    // ✅ DateTime (driver-aware)
    if (value is DateTime) {
      return _driver == DBDriver.mysql
          ? (value)
          : value.toIso8601String(); // Postgres is fine with ISO
    }

    // ✅ ISO DateTime string from JS / APIs
    if (value is String && looksLikeDateTime(value)) {
      try {
        final dt = DateTime.parse(value);
        return driver == DBDriver.mysql
            ? toMySqlDateTime(dt)
            : dt.toIso8601String();
      } catch (_) {
        return value; // not actually a datetime
      }
    }

    // Enums → store enum name
    if (value is Enum) return value.name;

    // Bool (MySQL expects 0/1, Postgres accepts bool directly)
    if (driver == DBDriver.mysql && value is bool) {
      return value ? 1 : 0;
    }

    // List → jsonEncode()
    if (value is List) {
      return jsonEncode(value);
    }

    // Map → jsonEncode()
    if (value is Map) {
      return jsonEncode(value);
    }

    // Object with toJson() → jsonEncode()
    final toJson = _getToJson(value);
    if (toJson != null) {
      return jsonEncode(toJson());
    }

    // Object with toMap() → jsonEncode()
    final toMap = _getToMap(value);
    if (toMap != null) {
      return jsonEncode(toMap());
    }

    // Default → return as-is
    return value;
  }

  static MapFn? _getToMap(dynamic obj) {
    try {
      final candidate = obj.toMap;
      if (candidate is MapFn) return candidate;
    } catch (_) {}
    return null;
  }

  static JsonFn? _getToJson(dynamic obj) {
    try {
      final candidate = obj.toJson;
      if (candidate is JsonFn) return candidate;
    } catch (_) {}
    return null;
  }

  static String? toMySqlDateTime(dynamic value) {
    if (value == null) return null;

    DateTime dt;

    if (value is DateTime) {
      dt = value.toUtc();
    } else if (value is String) {
      try {
        dt = DateTime.parse(value).toUtc();
      } catch (_) {
        // Not a date string, return as-is
        return value;
      }
    } else {
      return value.toString();
    }

    return dt
        .toIso8601String()
        .replaceFirst('T', ' ')
        .replaceAll(RegExp(r'\.\d+Z?$'), '');
  }
}

typedef JsonMap = Map<String, dynamic>;
typedef MapFn = JsonMap Function();
typedef JsonFn = JsonMap Function();

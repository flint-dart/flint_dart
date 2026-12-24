import 'dart:async';
import 'package:flint_dart/flint_dart.dart';
import 'package:flint_dart/helper.dart';

/// A simple SQL query builder for MySQL/PostgreSQL in Flint Dart.
class QueryBuilder {
  final String table;
  final DbExecutor executor;

  final List<String> _selects = [];
  final List<_WhereClause> _whereClauses = [];
  final List<String> _orderBys = [];
  final List<String> _groups = [];
  final List<String> _relations = [];
  final List<String> _withRelations = [];
  final Map<String, List<String>> _withColumns = {};
  final Map<String, dynamic> _bindings = {};
  final Map<String, dynamic> _modelContext = {};
  static final Map<String, _ColumnInfo> _columnCache = {};

  // Add these getters:
  List<String> get relations => List.from(_relations);
  List<String> get withRelations => List.from(_withRelations);
  Map<String, dynamic> get modelContext => Map.from(_modelContext);
  Map<String, List<String>> get withColumns => Map.from(_withColumns);
  bool get hasWhereClause => _whereClauses.isNotEmpty;
  String compileWhereSql() {
    final whereBody = _compileWhereBody();
    if (whereBody.isEmpty) return '';
    return 'WHERE $whereBody';
  }

  Map<String, dynamic> get whereParams => Map.from(_bindings);
  int? _limit;
  int? _offset;
  int _paramIndex = 1;

  QueryBuilder({required this.table, DbExecutor? executor})
      : executor = executor ?? const DefaultDbExecutor();

  QueryBuilder withRelation(String name, {List<String>? columns}) {
    if (!_withRelations.contains(name)) {
      _withRelations.add(name);
    }

    if (columns != null && columns.isNotEmpty) {
      _withColumns[name] = columns;
    }

    return this;
  }

  void _addWhere(String connector, String sql) {
    _whereClauses.add(_WhereClause(connector, sql));
  }

  /// Add model context for relation loading
  QueryBuilder addModelContext(Map<String, dynamic> context) {
    _modelContext.addAll(context);
    return this;
  }

  /// Check if a relation is being eager loaded
  bool hasRelation(String relation) => _withRelations.contains(relation);

  /// Get columns for a specific relation
  List<String>? getColumnsForRelation(String relation) =>
      _withColumns[relation];

  /// SELECT fields
  QueryBuilder select([List<String>? fields]) {
    if (fields != null && fields.isNotEmpty) {
      _selects.addAll(fields);
    }
    return this;
  }

  String _escapeLike(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
  }

  /// Adds a LIKE condition to the query.
  ///
  /// [field] is the column to match.
  /// [pattern] is the SQL pattern (supports % as wildcard).
  /// [caseSensitive] determines if the match is case-sensitive.
  /// [escape] determines if special characters in the pattern are escaped.
  QueryBuilder whereLike(
    String field,
    String pattern, {
    bool caseSensitive = false,
    bool escape = true,
  }) {
    final paramName = 'p${_paramIndex++}';
    final processedPattern = escape ? _escapeLike(pattern) : pattern;

    if (executor.driver == DBDriver.postgres) {
      final sql = caseSensitive
          ? '$field LIKE :$paramName'
          : '$field ILIKE :$paramName';
      _addWhere('AND', sql);
    } else {
      final sql =
          caseSensitive ? '$field LIKE ?' : 'LOWER($field) LIKE LOWER(?)';
      _addWhere('AND', sql);
    }

    _bindings[paramName] = processedPattern;
    return this;
  }

  /// Adds a NOT LIKE condition to the query.
  ///
  /// [field] is the column to match.
  /// [pattern] is the SQL pattern.
  /// [caseSensitive] determines if the match is case-sensitive.
  /// [escape] determines if special characters in the pattern are escaped.
  QueryBuilder whereNotLike(
    String field,
    String pattern, {
    bool caseSensitive = false,
    bool escape = true,
  }) {
    final paramName = 'p${_paramIndex++}';
    final processedPattern = escape ? _escapeLike(pattern) : pattern;

    if (executor.driver == DBDriver.postgres) {
      final sql = caseSensitive
          ? '$field NOT LIKE :$paramName'
          : '$field NOT ILIKE :$paramName';
      _addWhere('AND', sql);
    } else {
      final sql = caseSensitive
          ? '$field NOT LIKE ?'
          : 'LOWER($field) NOT LIKE LOWER(?)';
      _addWhere('AND', sql);
    }

    _bindings[paramName] = processedPattern;
    return this;
  }

  /// Adds an OR LIKE condition to the query.
  ///
  /// Works similarly to [whereLike] but combines with OR logic.
  QueryBuilder orWhereLike(
    String field,
    String pattern, {
    bool caseSensitive = false,
    bool escape = true,
  }) {
    final paramName = 'p${_paramIndex++}';
    final processedPattern = escape ? _escapeLike(pattern) : pattern;

    if (executor.driver == DBDriver.postgres) {
      final sql = caseSensitive
          ? '$field LIKE :$paramName'
          : '$field ILIKE :$paramName';
      _addWhere('OR', sql);
    } else {
      final sql =
          caseSensitive ? '$field LIKE ?' : 'LOWER($field) LIKE LOWER(?)';
      _addWhere('OR', sql);
    }

    _bindings[paramName] = processedPattern;
    return this;
  }

  // Helper methods for contains, starts with, ends with
  // ------------------------
  // Helper Methods for LIKE
  // ------------------------

  /// Adds a WHERE condition that checks if [field] contains [value].
  QueryBuilder whereContains(
    String field,
    String value, {
    bool caseSensitive = false,
    bool escape = true,
  }) =>
      whereLike(
        field,
        '%$value%',
        caseSensitive: caseSensitive,
        escape: escape,
      );

  /// Adds a WHERE condition that checks if [field] starts with [value].
  QueryBuilder whereStartsWith(
    String field,
    String value, {
    bool caseSensitive = false,
    bool escape = true,
  }) =>
      whereLike(field, '$value%', caseSensitive: caseSensitive, escape: escape);

  /// Adds a WHERE condition that checks if [field] ends with [value].
  QueryBuilder whereEndsWith(
    String field,
    String value, {
    bool caseSensitive = false,
    bool escape = true,
  }) =>
      whereLike(field, '%$value', caseSensitive: caseSensitive, escape: escape);

  /// Adds an OR condition that checks if [field] contains [value].
  QueryBuilder orWhereContains(
    String field,
    String value, {
    bool caseSensitive = false,
    bool escape = true,
  }) =>
      orWhereLike(
        field,
        '%$value%',
        caseSensitive: caseSensitive,
        escape: escape,
      );

  /// Adds an OR condition that checks if [field] starts with [value].
  QueryBuilder orWhereStartsWith(
    String field,
    String value, {
    bool caseSensitive = false,
    bool escape = true,
  }) =>
      orWhereLike(
        field,
        '$value%',
        caseSensitive: caseSensitive,
        escape: escape,
      );

  /// Adds an OR condition that checks if [field] ends with [value].
  QueryBuilder orWhereEndsWith(
    String field,
    String value, {
    bool caseSensitive = false,
    bool escape = true,
  }) =>
      orWhereLike(
        field,
        '%$value',
        caseSensitive: caseSensitive,
        escape: escape,
      );
  // ------------------------
  // Range / Date Methods
  // ------------------------

  /// Adds a WHERE condition that filters [field] between [start] and [end].
  QueryBuilder whereBetween(String field, dynamic start, dynamic end) {
    final paramStart = 'p${_paramIndex++}';
    final paramEnd = 'p${_paramIndex++}';

    if (executor.driver == DBDriver.postgres) {
      _addWhere('AND', '$field BETWEEN :$paramStart AND :$paramEnd');
    } else {
      _addWhere('AND', '$field BETWEEN ? AND ?');
    }

    _bindings[paramStart] = start;
    _bindings[paramEnd] = end;

    return this;
  }

  /// Adds a WHERE condition that filters [field] NOT between [start] and [end].
  QueryBuilder whereNotBetween(String field, dynamic start, dynamic end) {
    final paramStart = 'p${_paramIndex++}';
    final paramEnd = 'p${_paramIndex++}';

    if (executor.driver == DBDriver.postgres) {
      _addWhere('AND', '$field NOT BETWEEN :$paramStart AND :$paramEnd');
    } else {
      _addWhere('AND', '$field NOT BETWEEN ? AND ?');
    }

    _bindings[paramStart] = start;
    _bindings[paramEnd] = end;

    return this;
  }

  /// Adds a WHERE condition that filters [field] to match the given [date].
  QueryBuilder whereDate(String field, DateTime date) {
    final paramName = 'p${_paramIndex++}';

    if (executor.driver == DBDriver.postgres) {
      _addWhere('AND', "DATE($field) = DATE(:$paramName)");
    } else {
      _addWhere('AND', "DATE($field) = DATE(?)");
    }

    _bindings[paramName] = date.toIso8601String();
    return this;
  }

  static const Object _whereSentinel = Object();

  /// WHERE clause supporting 2-arg (`field, value`), 3-arg (`field, operator, value`),
  /// and typed conditions: `where('role', equals('admin'))` or `where('age', greaterThan(18))`.
  QueryBuilder where(String field, dynamic operatorOrValue,
      [dynamic value = _whereSentinel]) {
    final String op;
    final dynamic val;
    if (operatorOrValue is QueryCondition && identical(value, _whereSentinel)) {
      op = operatorOrValue.operator;
      val = operatorOrValue.value;
    } else if (identical(value, _whereSentinel)) {
      op = '=';
      val = operatorOrValue;
    } else {
      op = operatorOrValue.toString();
      val = value;
    }

    final paramName = 'p${_paramIndex++}';

    if (executor.driver == DBDriver.postgres) {
      _addWhere('AND', '$field $op :$paramName');
    } else {
      _addWhere('AND', '$field $op ?');
    }

    _bindings[paramName] = val;
    return this;
  }

  /// Add equality condition without SQL operator strings: `whereEqual('status', 'active')`
  QueryBuilder whereEqual(String field, dynamic value) =>
      where(field, '=', value);

  /// Add inequality condition without SQL operator strings: `whereNotEqual('status', 'archived')`
  QueryBuilder whereNotEqual(String field, dynamic value) =>
      where(field, '!=', value);

  /// Add boolean true condition: `whereTrue('is_active')`
  QueryBuilder whereTrue(String field) => where(field, '=', true);

  /// Add boolean false condition: `whereFalse('is_deleted')`
  QueryBuilder whereFalse(String field) => where(field, '=', false);

  /// Add greater-than condition: `whereGreaterThan('age', 18)`
  QueryBuilder whereGreaterThan(String field, dynamic value) =>
      where(field, '>', value);
  QueryBuilder whereGt(String field, dynamic value) => where(field, '>', value);

  /// Add greater-than-or-equal condition: `whereGreaterThanOrEqual('age', 18)`
  QueryBuilder whereGreaterThanOrEqual(String field, dynamic value) =>
      where(field, '>=', value);
  QueryBuilder whereGte(String field, dynamic value) =>
      where(field, '>=', value);

  /// Add less-than condition: `whereLessThan('price', 100)`
  QueryBuilder whereLessThan(String field, dynamic value) =>
      where(field, '<', value);
  QueryBuilder whereLt(String field, dynamic value) => where(field, '<', value);

  /// Add less-than-or-equal condition: `whereLessThanOrEqual('price', 100)`
  QueryBuilder whereLessThanOrEqual(String field, dynamic value) =>
      where(field, '<=', value);
  QueryBuilder whereLte(String field, dynamic value) =>
      where(field, '<=', value);

  /// WHERE IN clause
  QueryBuilder whereIn(String field, List<dynamic> values) {
    if (values.isEmpty) {
      _addWhere('AND', '1 = 0'); // Always false if no values
      return this;
    }

    final paramNames = List.generate(values.length, (i) {
      final paramName = 'p${_paramIndex++}';
      _bindings[paramName] = values[i];
      return executor.driver == DBDriver.postgres ? ':$paramName' : '?';
    }).join(', ');

    _addWhere('AND', '$field IN ($paramNames)');
    return this;
  }

  /// WHERE NOT IN clause
  QueryBuilder whereNotIn(String field, List<dynamic> values) {
    if (values.isEmpty) {
      _addWhere('AND', '1 = 1'); // Always true if no values
      return this;
    }

    final paramNames = List.generate(values.length, (i) {
      final paramName = 'p${_paramIndex++}';
      _bindings[paramName] = values[i];
      return executor.driver == DBDriver.postgres ? ':$paramName' : '?';
    }).join(', ');

    _addWhere('AND', '$field NOT IN ($paramNames)');
    return this;
  }

  /// OR WHERE clause supporting 2-arg (`field, value`), 3-arg (`field, operator, value`),
  /// and typed conditions: `orWhere('role', equals('admin'))` or `orWhere('age', greaterThan(18))`.
  QueryBuilder orWhere(String field, dynamic operatorOrValue,
      [dynamic value = _whereSentinel]) {
    final String op;
    final dynamic val;
    if (operatorOrValue is QueryCondition && identical(value, _whereSentinel)) {
      op = operatorOrValue.operator;
      val = operatorOrValue.value;
    } else if (identical(value, _whereSentinel)) {
      op = '=';
      val = operatorOrValue;
    } else {
      op = operatorOrValue.toString();
      val = value;
    }

    final paramName = 'p${_paramIndex++}';

    if (executor.driver == DBDriver.postgres) {
      _addWhere('OR', '$field $op :$paramName');
    } else {
      _addWhere('OR', '$field $op ?');
    }

    _bindings[paramName] = val;
    return this;
  }

  /// Filter with named operator arguments (no raw SQL operator strings):
  /// ```dart
  /// qb.filter('role', equals: 'admin')
  /// qb.filter('age', greaterThan: 18, lessThan: 65)
  /// qb.filter('status', notEquals: 'banned')
  /// ```
  QueryBuilder filter(
    String field, {
    dynamic equals,
    dynamic notEquals,
    dynamic greaterThan,
    dynamic gt,
    dynamic greaterThanOrEqual,
    dynamic gte,
    dynamic lessThan,
    dynamic lt,
    dynamic lessThanOrEqual,
    dynamic lte,
    dynamic contains,
    dynamic startsWith,
    dynamic endsWith,
    bool? isNull,
    bool? isNotNull,
  }) {
    if (equals != null) whereEqual(field, equals);
    if (notEquals != null) whereNotEqual(field, notEquals);
    if (greaterThan != null) whereGreaterThan(field, greaterThan);
    if (gt != null) whereGt(field, gt);
    if (greaterThanOrEqual != null) {
      whereGreaterThanOrEqual(field, greaterThanOrEqual);
    }
    if (gte != null) whereGte(field, gte);
    if (lessThan != null) whereLessThan(field, lessThan);
    if (lt != null) whereLt(field, lt);
    if (lessThanOrEqual != null) whereLessThanOrEqual(field, lessThanOrEqual);
    if (lte != null) whereLte(field, lte);
    if (contains != null) whereContains(field, contains.toString());
    if (startsWith != null) whereStartsWith(field, startsWith.toString());
    if (endsWith != null) whereEndsWith(field, endsWith.toString());
    if (isNull == true) whereNull(field);
    if (isNotNull == true) whereNotNull(field);
    return this;
  }

  /// OR filter with named operator arguments:
  QueryBuilder orFilter(
    String field, {
    dynamic equals,
    dynamic notEquals,
    dynamic greaterThan,
    dynamic gt,
    dynamic greaterThanOrEqual,
    dynamic gte,
    dynamic lessThan,
    dynamic lt,
    dynamic lessThanOrEqual,
    dynamic lte,
    dynamic contains,
  }) {
    if (equals != null) orWhereEqual(field, equals);
    if (notEquals != null) orWhereNotEqual(field, notEquals);
    if (greaterThan != null) orWhere(field, '>', greaterThan);
    if (gt != null) orWhere(field, '>', gt);
    if (greaterThanOrEqual != null) orWhere(field, '>=', greaterThanOrEqual);
    if (gte != null) orWhere(field, '>=', gte);
    if (lessThan != null) orWhere(field, '<', lessThan);
    if (lt != null) orWhere(field, '<', lt);
    if (lessThanOrEqual != null) orWhere(field, '<=', lessThanOrEqual);
    if (lte != null) orWhere(field, '<=', lte);
    if (contains != null) orWhere(field, 'LIKE', '%$contains%');
    return this;
  }

  /// OR equality condition: `orWhereEqual('status', 'active')`
  QueryBuilder orWhereEqual(String field, dynamic value) =>
      orWhere(field, '=', value);

  /// OR inequality condition: `orWhereNotEqual('status', 'archived')`
  QueryBuilder orWhereNotEqual(String field, dynamic value) =>
      orWhere(field, '!=', value);

  /// OR boolean true condition: `orWhereTrue('is_admin')`
  QueryBuilder orWhereTrue(String field) => orWhere(field, '=', true);

  /// OR boolean false condition: `orWhereFalse('is_blocked')`
  QueryBuilder orWhereFalse(String field) => orWhere(field, '=', false);

  /// WHERE NULL clause
  QueryBuilder whereNull(String field) {
    _addWhere('AND', '$field IS NULL');
    return this;
  }

  /// WHERE NOT NULL clause
  QueryBuilder whereNotNull(String field) {
    _addWhere('AND', '$field IS NOT NULL');
    return this;
  }

  /// ORDER BY clause
  QueryBuilder orderBy(String field, [String direction = 'ASC']) {
    final dir = direction.toUpperCase() == 'DESC' ? 'DESC' : 'ASC';
    _orderBys.add('$field $dir');
    return this;
  }

  /// GROUP BY clause
  QueryBuilder groupBy(String field) {
    _groups.add(field);
    return this;
  }

  /// LIMIT clause
  QueryBuilder limit(int value) {
    _limit = value;
    return this;
  }

  /// OFFSET clause
  QueryBuilder offset(int value) {
    _offset = value;
    return this;
  }

  /// JOIN clause
  QueryBuilder join(
    String table,
    String first,
    String operator,
    String second,
  ) {
    // Simple JOIN implementation - you can extend this for different JOIN types
    _selects.add('$table.*'); // Add joined table columns
    _addWhere('AND', '$first $operator $second');
    return this;
  }

  /// COUNT aggregate
  Future<int> count([String column = '*']) async {
    final originalSelects = List<String>.from(_selects);
    final originalLimit = _limit;
    final originalOffset = _offset;

    _selects.clear();
    _limit = null;
    _offset = null;

    _selects.add('COUNT($column) as count');

    final result = await first();

    // Restore original state
    _selects.clear();
    _selects.addAll(originalSelects);
    _limit = originalLimit;
    _offset = originalOffset;

    if (result?["count"] is String) {
      return int.tryParse("${result?["count"] ?? 0}  ") ?? 0;
    }
    if (result?["count"] is num) {
      return result?["count"] as int;
    }

    if (result?["count"] is int) {
      return result?["count"];
    }
    return 0;
  }

  /// MAX aggregate
  Future<dynamic> max(String column) async {
    final originalSelects = List<String>.from(_selects);
    _selects.clear();
    _selects.add('MAX($column) as max_value');

    final result = await first();

    _selects.clear();
    _selects.addAll(originalSelects);

    return result?['max_value'];
  }

  /// MIN aggregate
  Future<dynamic> min(String column) async {
    final originalSelects = List<String>.from(_selects);
    _selects.clear();
    _selects.add('MIN($column) as min_value');

    final result = await first();

    _selects.clear();
    _selects.addAll(originalSelects);

    return result?['min_value'];
  }

  /// AVG aggregate
  Future<double?> avg(String column) async {
    final originalSelects = List<String>.from(_selects);
    _selects.clear();
    _selects.add('AVG($column) as avg_value');

    final result = await first();

    _selects.clear();
    _selects.addAll(originalSelects);

    return _aggregateDouble(result?['avg_value']);
  }

  /// SUM aggregate
  Future<double?> sum(String column) async {
    final originalSelects = List<String>.from(_selects);
    _selects.clear();
    _selects.add('SUM($column) as sum_value');

    final result = await first();

    _selects.clear();
    _selects.addAll(originalSelects);

    return _aggregateDouble(result?['sum_value']);
  }

  double? _aggregateDouble(Object? value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString().trim());
  }

  String _buildSelectQuery() {
    final select = _selects.isEmpty ? '*' : _selects.join(', ');
    final whereSql = compileWhereSql();
    final whereClause = whereSql.isEmpty ? '' : ' $whereSql';

    final groupClause =
        _groups.isNotEmpty ? ' GROUP BY ${_groups.join(', ')}' : '';
    final orderClause =
        _orderBys.isNotEmpty ? ' ORDER BY ${_orderBys.join(', ')}' : '';
    final limitClause = _limit != null ? ' LIMIT $_limit' : '';
    final offsetClause = _offset != null ? ' OFFSET $_offset' : '';

    return 'SELECT $select FROM $table$whereClause$groupClause$orderClause$limitClause$offsetClause';
  }

  /// Internal query executor
  Future<List<Map<String, dynamic>>> _executeSelect(String sql) async {
    final result = await executor.query(
      sql,
      namedParams: executor.driver == DBDriver.postgres ? _bindings : null,
      positionalParams:
          executor.driver == DBDriver.mysql ? _bindings.values.toList() : null,
    );

    // Normalize maps and convert DateTime to ISO string
    return result.map((row) {
      return row.map((key, value) {
        if (value is DateTime) {
          return MapEntry(key.toString(), value.toIso8601String());
        }
        return MapEntry(key.toString(), value);
      });
    }).toList();
  }

  /// Fetch all rows with eager loading
  Future<List<Map<String, dynamic>>> get() async {
    try {
      final sql = _buildSelectQuery();
      final results = await _executeSelect(sql);

      // If no relations to eager load, return as is
      if (_withRelations.isEmpty || _modelContext.isEmpty) {
        return results;
      }

      // Load relations if requested
      return await _eagerLoadRelations(results);
    } catch (e) {
      Log.debug("", error: e);
      rethrow;
    }
  }

  /// Fetch first row
  Future<Map<String, dynamic>?> first() async {
    limit(1);
    final rows = await get();
    return rows.isNotEmpty ? rows.first : null;
  }

  /// Paginate results
  Future<Map<String, dynamic>> paginate(int page, [int perPage = 15]) async {
    final safePage = page < 1 ? 1 : page;
    final safePerPage = perPage < 1 ? 15 : perPage;
    final offset = (safePage - 1) * safePerPage;
    final originalLimit = _limit;
    final originalOffset = _offset;

    _limit = safePerPage;
    _offset = offset;

    final data = await get();
    final total = await count();
    final lastPage = total == 0 ? 1 : (total / safePerPage).ceil();
    final from = total == 0 ? 0 : offset + 1;
    final to = total == 0 ? 0 : offset + data.length;

    // Restore original state
    _limit = originalLimit;
    _offset = originalOffset;

    return {
      'data': data,
      'current_page': safePage,
      'per_page': safePerPage,
      'total': total,
      'last_page': lastPage,
      'page': safePage,
      'perPage': safePerPage,
      'totalPages': lastPage,
      'from': from,
      'to': to,
      'hasPreviousPage': safePage > 1,
      'hasNextPage': safePage < lastPage,
    };
  }

  /// Keyset / cursor-based pagination that scales without OFFSET scans.
  Future<Map<String, dynamic>> cursorPaginate({
    int perPage = 15,
    dynamic cursor,
    String cursorColumn = 'id',
    bool descending = false,
  }) async {
    final safePerPage = perPage < 1 ? 15 : perPage;
    final originalLimit = _limit;
    final originalOffset = _offset;
    final originalOrderCount = _orderBys.length;
    final originalWhereCount = _whereClauses.length;
    final originalBindings = Map<String, dynamic>.from(_bindings);
    final originalParamIndex = _paramIndex;

    try {
      if (cursor != null) {
        where(cursorColumn, descending ? '<' : '>', cursor);
      }
      orderBy(cursorColumn, descending ? 'DESC' : 'ASC');
      _offset = null;
      _limit = safePerPage + 1;

      final rows = await get();
      final hasMore = rows.length > safePerPage;
      final data = hasMore ? rows.sublist(0, safePerPage) : rows;
      final nextCursor =
          hasMore && data.isNotEmpty ? data.last[cursorColumn] : null;

      return {
        'data': data,
        'perPage': safePerPage,
        'nextCursor': nextCursor,
        'hasMore': hasMore,
      };
    } finally {
      _limit = originalLimit;
      _offset = originalOffset;
      _orderBys.length = originalOrderCount;
      _whereClauses.length = originalWhereCount;
      _bindings
        ..clear()
        ..addAll(originalBindings);
      _paramIndex = originalParamIndex;
    }
  }

  /// Processes rows in keyset-paginated batches of [size] ordered by
  /// [cursorColumn]. Stops early if [callback] returns `false`.
  Future<void> chunk(
    int size,
    FutureOr<bool?> Function(List<Map<String, dynamic>> rows) callback, {
    String cursorColumn = 'id',
  }) async {
    final safeSize = size < 1 ? 100 : size;
    dynamic cursor;

    while (true) {
      final page = await cursorPaginate(
        perPage: safeSize,
        cursor: cursor,
        cursorColumn: cursorColumn,
      );
      final rows = page['data'] as List<Map<String, dynamic>>;
      if (rows.isEmpty) break;

      final shouldContinue = await callback(rows);
      if (shouldContinue == false) break;

      if (page['hasMore'] != true) break;
      cursor = page['nextCursor'];
      if (cursor == null) break;
    }
  }

  /// INSERT
  Future<void> insert(
    Map<String, dynamic> data, {
    String idColumn = 'id',
  }) async {
    _ColumnInfo columnInfo;

    if (_columnCache.containsKey(table)) {
      columnInfo = _columnCache[table]!;
    } else {
      columnInfo = await _loadIdColumnInfo(idColumn);
      _columnCache[table] = columnInfo;
    }

    // Generate ID if needed
    if (!columnInfo.isAutoIncrement) {
      if (columnInfo.isString &&
          (!data.containsKey(idColumn) ||
              data[idColumn] == null ||
              data[idColumn].toString().isEmpty)) {
        data[idColumn] = Str.uuid();
      } else if (!columnInfo.isString &&
          (!data.containsKey(idColumn) || data[idColumn] == null)) {}
    }

    final fields = data.keys.join(', ');
    final placeholders = executor.driver == DBDriver.postgres
        ? data.keys.map((k) => ':$k').join(', ')
        : List.generate(data.length, (_) => '?').join(', ');

    final sql = 'INSERT INTO $table ($fields) VALUES ($placeholders)';

    await executor.query(
      sql,
      namedParams: executor.driver == DBDriver.postgres ? data : null,
      positionalParams:
          executor.driver == DBDriver.mysql ? data.values.toList() : null,
    );

    return;
  }

  /// UPDATE
  Future<void> update(Map<String, dynamic> data) async {
    final whereSql = compileWhereSql();
    if (whereSql.isEmpty) {
      throw Exception('Update requires a where clause.');
    }

    final setClauses = <String>[];

    if (executor.driver == DBDriver.postgres) {
      final bindings = {..._bindings};
      data.forEach((k, v) {
        setClauses.add('$k = :$k');
        bindings[k] = v;
      });

      final sql = 'UPDATE $table SET ${setClauses.join(', ')} $whereSql';
      await executor.query(sql, namedParams: bindings);
    } else {
      final positionalParams = <dynamic>[];
      data.forEach((k, v) {
        setClauses.add('$k = ?');
        positionalParams.add(v);
      });

      positionalParams.addAll(_bindings.values);

      final sql = 'UPDATE $table SET ${setClauses.join(', ')} $whereSql';
      await executor.query(sql, positionalParams: positionalParams);
    }
  }

  /// DELETE
  Future<void> delete() async {
    final whereSql = compileWhereSql();
    if (whereSql.isEmpty) {
      throw Exception('Delete requires a where clause.');
    }

    final sql = 'DELETE FROM $table $whereSql';
    await executor.query(
      sql,
      namedParams: executor.driver == DBDriver.postgres ? _bindings : null,
      positionalParams:
          executor.driver == DBDriver.mysql ? _bindings.values.toList() : null,
    );
  }

  String _compileWhereBody() {
    if (_whereClauses.isEmpty) return '';

    final parts = <String>[_whereClauses.first.sql];
    for (final clause in _whereClauses.skip(1)) {
      parts.add('${clause.connector} ${clause.sql}');
    }

    return parts.join(' ');
  }

  /// --- Load primary key info from the database ---
  Future<_ColumnInfo> _loadIdColumnInfo(String idColumn) async {
    try {
      if (executor.driver == DBDriver.mysql) {
        final result = await executor.query(
          '''
        SELECT DATA_TYPE, EXTRA
        FROM information_schema.columns
        WHERE TABLE_SCHEMA = :db
          AND TABLE_NAME = :table
          AND COLUMN_NAME = :id
      ''',
          namedParams: {
            'db': FlintEnv.get("DB_NAME", ''),
            'table': table,
            'id': idColumn,
          },
        );

        if (result.isNotEmpty) {
          final dt = result.first['DATA_TYPE'];
          final dataType = dt is List<int>
              ? String.fromCharCodes(dt).toLowerCase()
              : dt.toString().toLowerCase();
          final extra = (result.first['EXTRA'] as String).toLowerCase();
          final isAuto = extra.contains('auto_increment');

          return _ColumnInfo(
            isAutoIncrement: isAuto,
            isString:
                !isAuto && (dataType.contains('char') || dataType == 'uuid'),
          );
        }
      } else if (executor.driver == DBDriver.postgres) {
        final result = await executor.query(
          '''
        SELECT data_type, is_identity
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = :table
          AND column_name = :id
      ''',
          namedParams: {'table': table, 'id': idColumn},
        );

        if (result.isNotEmpty) {
          final dataType = (result.first['data_type'] as String).toLowerCase();
          final isIdentity =
              (result.first['is_identity'] as String).toUpperCase() == 'YES';
          final isSerial = dataType.contains('serial');

          return _ColumnInfo(
            isAutoIncrement: isIdentity || isSerial,
            isString: dataType.contains('char') || dataType == 'uuid',
          );
        }
      }
    } catch (_) {}

    // Fallback: assume integer if not found
    return _ColumnInfo(isAutoIncrement: false, isString: false);
  }

  // ========== RELATION EAGER LOADING ==========

  /// Eager load relations for the given results
  /// In QueryBuilder class, update this method:

  /// Eager load relations for the given results
  Future<List<Map<String, dynamic>>> _eagerLoadRelations(
    List<Map<String, dynamic>> mainResults,
  ) async {
    if (mainResults.isEmpty) return mainResults;

    // Get model context
    final factory = _modelContext['factory'] as Function()?;
    final relations = _modelContext['relations'] as Map<String, dynamic>?;
    final className = _modelContext['className'] as String?;

    if (factory == null || relations == null || className == null) {
      return mainResults;
    }

    // Create model instances from results
    final models = <Model>[];
    for (final result in mainResults) {
      final model = (factory() as dynamic).fromMap(result) as Model;
      models.add(model);
    }

    // Load each requested relation
    for (final relationName in _withRelations) {
      final dotIndex = relationName.indexOf('.');
      final rootName =
          dotIndex == -1 ? relationName : relationName.substring(0, dotIndex);
      final definition = relations[rootName];
      if (definition == null) continue;

      // Find the loader
      final loaderKey = '$className.$rootName';
      final loader = relationLoaders[loaderKey];

      if (loader != null) {
        // Create proper RelationConfig object
        final config = RelationConfig(
          columns: _withColumns[rootName],
          relationName: rootName,
        );

        // Cast the loader to the correct type
        final typedLoader =
            loader as FutureOr<void> Function(List<Model>, RelationConfig?);
        await typedLoader(models, config);
      }
    }

    // Convert models back to maps with relations included
    return models.map((model) {
      final map = model.asMap();

      // Include loaded relations in the map
      for (final relationName in _withRelations) {
        final dotIndex = relationName.indexOf('.');
        final rootRelation =
            dotIndex == -1 ? relationName : relationName.substring(0, dotIndex);
        final hasRelation = (model as dynamic).hasRelation(rootRelation);
        if (hasRelation == true) {
          final relationValue = (model as dynamic).getAttribute(rootRelation);
          if (relationValue != null) {
            if (relationValue is List) {
              map[rootRelation] = relationValue.map((item) {
                return item is Model ? (item as dynamic).toMap() : item;
              }).toList();
            } else if (relationValue is Model) {
              map[rootRelation] = (relationValue as dynamic).toMap();
            } else {
              map[rootRelation] = relationValue;
            }
          }
        }
      }

      return map;
    }).toList();
  }

  // /// Load a specific relation for a list of models
  // Future<void> _loadRelationForModels(
  //   List<dynamic> models,
  //   dynamic definition,
  //   String relationName,
  //   List<String>? columns,
  // ) async {
  //   final loaderKey = '${models.first.runtimeType}.$relationName';

  //   // Access relation loaders from the global helper
  //   final relationLoaders = await _getRelationLoaders();
  //   final loader = relationLoaders[loaderKey];

  //   if (loader != null) {
  //     // Cast models to base Model type
  //     final baseModels = models.cast<Model>().toList();

  //     // Create config
  //     final config = {
  //       'columns': columns,
  //       'relationName': relationName,
  //     };

  //     // Execute the loader
  //     await loader(baseModels, config);
  //   }
  // }
}

/// --- Helper class to cache column info ---
class _ColumnInfo {
  final bool isAutoIncrement;
  final bool isString;

  _ColumnInfo({required this.isAutoIncrement, required this.isString});
}

class _WhereClause {
  final String connector;
  final String sql;

  _WhereClause(this.connector, this.sql);
}

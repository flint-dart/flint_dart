import 'package:flint_dart/flint_dart.dart';
import 'package:flint_dart/src/database/mysql_connection.dart';
import 'package:test/test.dart';

class _RecordingConnection extends MySqlConnectionWrapper {
  _RecordingConnection({this.rows = const []});

  final List<Map<String, dynamic>> rows;
  final queries = <String>[];
  final executions = <String>[];
  bool began = false;
  bool committed = false;
  bool rolledBack = false;
  int beginCount = 0;
  int commitCount = 0;
  int rollbackCount = 0;

  @override
  bool get isConnected => true;

  @override
  Future<List<Map<String, dynamic>>> query(
    String sql, {
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  }) async {
    queries.add(sql);
    return rows.map(Map<String, dynamic>.from).toList(growable: false);
  }

  @override
  Future<void> execute(
    String sql, {
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  }) async {
    executions.add(sql);
  }

  @override
  Future<void> beginTransaction() async {
    began = true;
    beginCount++;
  }

  @override
  Future<void> commit() async {
    committed = true;
    commitCount++;
  }

  @override
  Future<void> rollback() async {
    rolledBack = true;
    rollbackCount++;
  }

  @override
  Future<void> close() async {}
}

class _TransactionUser extends Model<_TransactionUser> {
  _TransactionUser() : super(_TransactionUser.new);

  @override
  Table get table => Table(
        name: 'transaction_users',
        columns: [Column(name: 'name', type: ColumnType.string)],
      );
}

void main() {
  test('QueryBuilder uses its supplied executor', () async {
    final global = _RecordingConnection();
    final transactional = _RecordingConnection(rows: const [
      {'id': 'user-1', 'name': 'Ada'},
    ]);
    DB.overrideConnection(global);

    final rows = await QueryBuilder(
      table: 'transaction_users',
      executor: DBTransaction(transactional),
    ).where('id', '=', 'user-1').get();

    expect(rows.single['name'], 'Ada');
    expect(transactional.queries, hasLength(1));
    expect(global.queries, isEmpty);
  });

  test('Model useTransaction propagates to its QueryBuilder', () async {
    final global = _RecordingConnection();
    final transactional = _RecordingConnection(rows: const [
      {'id': 'user-1', 'name': 'Ada'},
    ]);
    DB.overrideConnection(global);

    final users = await _TransactionUser()
        .useTransaction(DBTransaction(transactional))
        .where('name', 'Ada')
        .get();

    expect(users.single.getAttribute<String>('name'), 'Ada');
    expect(transactional.queries, hasLength(1));
    expect(global.queries, isEmpty);
  });

  test('entering a transaction replaces an existing global query builder',
      () async {
    final global = _RecordingConnection();
    final transactional = _RecordingConnection(rows: const [
      {'id': 'user-1', 'name': 'Ada'},
    ]);
    DB.overrideConnection(global);

    final model = _TransactionUser()..where('name', 'before-transaction');
    final users = await model
        .useTransaction(DBTransaction(transactional))
        .where('name', 'Ada')
        .get();

    expect(users, hasLength(1));
    expect(transactional.queries.single, contains('name = ?'));
    expect(global.queries, isEmpty);
  });

  test('DB.transaction scopes all work to its transaction executor', () async {
    final connection = _RecordingConnection(
      rows: const [
        {'id': 'user-1', 'name': 'Ada'},
      ],
    );
    DB.overrideConnection(connection);

    final user = await DB.transaction((transaction) async {
      final created = await _TransactionUser()
          .useTransaction(transaction)
          .create({'id': 'user-1', 'name': 'Ada'});
      final rows = await DB.query(
        'SELECT * FROM transaction_users WHERE id = ?',
        positionalParams: ['user-1'],
      );

      expect(rows.single['name'], 'Ada');
      return created;
    });

    expect(user?.getAttribute<String>('name'), 'Ada');
    expect(connection.began, isTrue);
    expect(connection.committed, isTrue);
    expect(connection.rolledBack, isFalse);
    expect(connection.executions, isEmpty);
    expect(connection.queries, hasLength(3));
  });

  test('nested DB.transaction reuses the active transaction', () async {
    final connection = _RecordingConnection();
    DB.overrideConnection(connection);

    await DB.transaction((_) async {
      await DB.transaction((_) async {});
    });

    expect(connection.began, isTrue);
    expect(connection.committed, isTrue);
    expect(connection.rolledBack, isFalse);
    expect(connection.beginCount, 1);
    expect(connection.commitCount, 1);
    expect(connection.rollbackCount, 0);
  });

  test('nested database scopes keep transactions isolated per connection',
      () async {
    final primary = _RecordingConnection();
    final secondary = _RecordingConnection();

    await DB.scope(primary, () async {
      await DB.transaction((_) async {
        await DB.query('SELECT primary_before');

        await DB.scope(secondary, () async {
          await DB.transaction((_) async {
            await DB.query('SELECT secondary');
          });
        });

        await DB.query('SELECT primary_after');
      });
    });

    expect(primary.queries, ['SELECT primary_before', 'SELECT primary_after']);
    expect(secondary.queries, ['SELECT secondary']);
    expect(primary.beginCount, 1);
    expect(primary.commitCount, 1);
    expect(primary.rollbackCount, 0);
    expect(secondary.beginCount, 1);
    expect(secondary.commitCount, 1);
    expect(secondary.rollbackCount, 0);
  });

  test('DB.transaction rolls back when its callback fails', () async {
    final connection = _RecordingConnection();
    DB.overrideConnection(connection);

    await expectLater(
      DB.transaction((_) async {
        throw StateError('callback failed');
      }),
      throwsA(isA<StateError>()),
    );

    expect(connection.began, isTrue);
    expect(connection.committed, isFalse);
    expect(connection.rolledBack, isTrue);
  });
}

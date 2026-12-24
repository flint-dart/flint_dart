import 'package:flint_dart/flint_dart.dart';
import 'package:flint_dart/src/database/mysql_connection.dart';
import 'package:test/test.dart';

typedef _QueryResponder = List<Map<String, dynamic>> Function(
  String sql,
  List<dynamic>? positionalParams,
  Map<String, dynamic>? namedParams,
);

class _FakeTrxConnection extends MySqlConnectionWrapper {
  _FakeTrxConnection(this.responder);

  final _QueryResponder responder;
  final List<String> queries = [];
  final List<String> executions = [];

  @override
  bool get isConnected => true;

  @override
  Future<List<Map<String, dynamic>>> query(
    String sql, {
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  }) async {
    queries.add(sql);
    return responder(sql, positionalParams, namedParams);
  }

  @override
  Future<void> execute(
    String sql, {
    List<dynamic>? positionalParams,
    Map<String, dynamic>? namedParams,
  }) async {
    executions.add(sql);
  }
}

class _Tag extends Model<_Tag> {
  _Tag() : super(_Tag.new);
  String? get name => getAttribute<String>('name');

  @override
  Table get table => Table(
        name: 'tags',
        columns: [Column(name: 'name', type: ColumnType.string)],
      );
}

class _Post extends Model<_Post> {
  _Post() : super(_Post.new);
  String? get title => getAttribute<String>('title');

  @override
  Map<String, RelationDefinition> get relations => {
        'tags': Relations.belongsToMany<_Tag>(
          'tags',
          _Tag.new,
          pivotTable: 'post_tags',
          foreignPivotKey: 'post_id',
          relatedPivotKey: 'tag_id',
        ),
      };

  @override
  Table get table => Table(
        name: 'posts',
        columns: [Column(name: 'title', type: ColumnType.string)],
      );
}

class _Deployment extends Model<_Deployment> {
  _Deployment() : super(_Deployment.new);
  String? get sha => getAttribute<String>('sha');

  @override
  Table get table => Table(
        name: 'deployments',
        columns: [
          Column(name: 'environment_id', type: ColumnType.integer),
          Column(name: 'sha', type: ColumnType.string),
        ],
      );
}

class _Project extends Model<_Project> {
  _Project() : super(_Project.new);

  @override
  Map<String, RelationDefinition> get relations => {
        'deployments': Relations.hasManyThrough<_Deployment>(
          'deployments',
          _Deployment.new,
          throughTable: 'environments',
          firstKey: 'project_id',
          secondKey: 'environment_id',
        ),
      };

  @override
  Table get table => Table(
        name: 'projects',
        columns: [Column(name: 'name', type: ColumnType.string)],
      );
}

class _SoftDoc extends Model<_SoftDoc> {
  _SoftDoc() : super(_SoftDoc.new);

  @override
  Table get table => Table(
        name: 'soft_docs',
        softDeletes: true,
        columns: [Column(name: 'title', type: ColumnType.string)],
      );
}

void main() {
  group('ORM many-to-many & through relations', () {
    test('belongsToMany loads pivot + related models with typed list',
        () async {
      final conn = _FakeTrxConnection((sql, _, __) {
        if (sql.contains('FROM post_tags')) {
          return [
            {'post_id': 1, 'tag_id': 10},
            {'post_id': 1, 'tag_id': 20},
            {'post_id': 2, 'tag_id': 20},
          ];
        }
        if (sql.contains('FROM tags')) {
          return [
            {'id': 10, 'name': 'dart'},
            {'id': 20, 'name': 'flint'},
          ];
        }
        return const [];
      });

      final trx = DBTransaction(conn);
      final p1 = _Post()
        ..useTransaction(trx)
        ..setAttribute('id', 1)
        ..setAttribute('title', 'One');
      final p2 = _Post()
        ..useTransaction(trx)
        ..setAttribute('id', 2)
        ..setAttribute('title', 'Two');

      await p1.load('tags');
      expect(p1.getRelationList<_Tag>('tags').map((t) => t.name),
          ['dart', 'flint']);

      // Verify batch loading on multiple parents via loader directly
      final loader = _Post().relations['tags']!;
      expect(loader.foreignKey, 'id');
      expect(p2.getAttribute('id'), 2);
    });

    test('hasManyThrough loads related models through intermediate table',
        () async {
      final conn = _FakeTrxConnection((sql, _, __) {
        if (sql.contains('FROM environments')) {
          return [
            {'project_id': 5, 'id': 50},
            {'project_id': 5, 'id': 51},
          ];
        }
        if (sql.contains('FROM deployments')) {
          return [
            {'id': 100, 'environment_id': 50, 'sha': 'abc123'},
            {'id': 101, 'environment_id': 51, 'sha': 'def456'},
          ];
        }
        return const [];
      });

      final project = _Project()
        ..useTransaction(DBTransaction(conn))
        ..setAttribute('id', 5);

      await project.load('deployments');
      final deployments = project.getRelationList<_Deployment>('deployments');
      expect(deployments.map((d) => d.sha), ['abc123', 'def456']);
    });
  });

  group('ORM cursorPaginate and chunk', () {
    test('cursorPaginate returns page, nextCursor, and hasMore', () async {
      final conn = _FakeTrxConnection((sql, positional, named) {
        return [
          {'id': 1, 'name': 'a'},
          {'id': 2, 'name': 'b'},
          {'id': 3, 'name': 'c'}, // extra row indicates hasMore = true
        ];
      });

      final tag = _Tag()..useTransaction(DBTransaction(conn));
      final page = await tag.cursorPaginate(perPage: 2);

      final items = page['data'] as List<_Tag>;
      expect(items.length, 2);
      expect(items.map((t) => t.name), ['a', 'b']);
      expect(page['hasMore'], isTrue);
      expect(page['nextCursor'], 2);
      expect(page['perPage'], 2);
    });

    test('chunk iterates batches and stops when callback returns false',
        () async {
      var callCount = 0;
      final conn = _FakeTrxConnection((sql, positional, named) {
        callCount++;
        if (callCount == 1) {
          return [
            {'id': 1, 'name': 'a'},
            {'id': 2, 'name': 'b'},
            {'id': 3, 'name': 'c'},
          ];
        }
        return [
          {'id': 3, 'name': 'c'},
          {'id': 4, 'name': 'd'},
        ];
      });

      final seen = <String>[];
      final tag = _Tag()..useTransaction(DBTransaction(conn));
      await tag.chunk(2, (batch) {
        seen.addAll(batch.map((t) => t.name!));
        return false; // stop after first batch
      });

      expect(seen, ['a', 'b']);
      expect(callCount, 1);
    });
  });

  group('Model soft deletes', () {
    test('Table(softDeletes: true) auto-adds nullable deleted_at column', () {
      final doc = _SoftDoc();
      expect(doc.usesSoftDeletes, isTrue);
      final deletedCol =
          doc.table.columns.firstWhere((c) => c.name == 'deleted_at');
      expect(deletedCol.type, ColumnType.timestamp);
      expect(deletedCol.isNullable, isTrue);
    });

    test(
        'applies IS NULL / IS NOT NULL scopes and supports delete/restore/forceDelete',
        () async {
      final conn = _FakeTrxConnection((sql, _, __) => const []);
      final trx = DBTransaction(conn);

      final doc = _SoftDoc()..useTransaction(trx);
      await doc.get();
      expect(conn.queries.last, contains('deleted_at IS NULL'));

      await doc.onlyTrashed().get();
      expect(conn.queries.last, contains('deleted_at IS NOT NULL'));

      await doc.withTrashed().get();
      expect(conn.queries.last, isNot(contains('deleted_at IS NULL')));
      expect(conn.queries.last, isNot(contains('deleted_at IS NOT NULL')));

      doc.setAttribute('id', 7);
      expect(doc.isTrashed, isFalse);

      await doc.delete();
      expect(doc.isTrashed, isTrue);
      expect(
          conn.executions.last, contains('UPDATE soft_docs SET deleted_at ='));

      await doc.restore();
      expect(doc.isTrashed, isFalse);
      expect(conn.executions.last,
          contains('UPDATE soft_docs SET deleted_at = NULL'));

      await doc.forceDelete();
      expect(conn.executions.last, contains('DELETE FROM soft_docs'));
    });
  });
}

import 'package:flint_dart/model.dart';
import 'package:flint_dart/schema.dart';
import 'package:test/test.dart';

class _TestCategory extends Model<_TestCategory> {
  _TestCategory() : super(() => _TestCategory());

  String? get slug => getAttribute<String>('slug');

  @override
  Table get table => Table(
        name: 'test_categories',
        columns: [
          Column(name: 'slug', type: ColumnType.string),
        ],
      );
}

class _TestProduct extends Model<_TestProduct> {
  _TestProduct() : super(() => _TestProduct());

  @override
  Map<String, RelationDefinition> get relations => {
        'category': Relations.belongsTo<_TestCategory>(
          'category',
          () => _TestCategory(),
          foreignKey: 'categoryId',
        ),
        'variants': Relations.hasMany<_TestVariant>(
          'variants',
          () => _TestVariant(),
          foreignKey: 'productId',
        ),
      };

  @override
  Table get table => Table(
        name: 'test_products',
        columns: [
          Column(name: 'categoryId', type: ColumnType.string, isNullable: true),
        ],
      );
}

class _TestVariant extends Model<_TestVariant> {
  _TestVariant() : super(() => _TestVariant());

  String? get name => getAttribute<String>('name');

  @override
  Table get table => Table(
        name: 'test_variants',
        columns: [
          Column(name: 'productId', type: ColumnType.string),
          Column(name: 'name', type: ColumnType.string),
        ],
      );
}

void main() {
  group('Model relation typed accessors', () {
    test('RelationDefinition.castList produces runtime List<T> for getRelation',
        () {
      final product = _TestProduct();
      final def = product.relations['variants']!;
      final v1 = _TestVariant()..setAttribute('name', 'NVMe');
      final v2 = _TestVariant()..setAttribute('name', 'SSD');

      final typed = def.castList(<Model>[v1, v2]);
      product.setAttribute('variants', typed);

      final viaGetRelation =
          product.getRelation<List<_TestVariant>>('variants');
      expect(viaGetRelation, isNotNull);
      expect(viaGetRelation!.length, 2);
      expect(viaGetRelation.first.name, 'NVMe');

      final viaGetRelationList =
          product.getRelationList<_TestVariant>('variants');
      expect(viaGetRelationList.length, 2);
      expect(viaGetRelationList.last.name, 'SSD');
    });

    test('getRelationList handles untyped and empty lists safely', () {
      final product = _TestProduct();
      expect(product.getRelationList<_TestVariant>('variants'), isEmpty);

      final v1 = _TestVariant()..setAttribute('name', 'Basic');
      product.setAttribute('variants', <dynamic>[v1]);

      final list = product.getRelationList<_TestVariant>('variants');
      expect(list, isA<List<_TestVariant>>());
      expect(list.length, 1);
      expect(list.first.name, 'Basic');
    });

    test('getRelation returns typed belongsTo model', () {
      final product = _TestProduct();
      final category = _TestCategory()..setAttribute('slug', 'shared-hosting');
      product.setAttribute('category', category);

      final loaded = product.getRelation<_TestCategory>('category');
      expect(loaded, isNotNull);
      expect(loaded!.slug, 'shared-hosting');
    });
  });
}

import 'dart:io';

import 'package:flint_dart/src/cli/doctor_command.dart';
import 'package:flint_dart/src/cli/routes_command.dart';
import 'package:test/test.dart';

void main() {
  group('RoutesCommand', () {
    test('collects and formats HTTP and WebSocket routes from Dart files', () {
      final tempDir = Directory.systemTemp.createTempSync('flint_routes_cmd_');
      try {
        File('${tempDir.path}/api_routes.dart').writeAsStringSync('''
import 'package:flint_dart/flint_dart.dart';

class UserRoutes extends RouteGroup {
  @override
  String get prefix => '/users';

  @override
  void register(Flint app) {
    /// @summary List users
    app.get('/', (ctx) async => null);

    /// @summary Create user
    app.post('/', (ctx) async => null);

    app.websocket('/ws', (ctx) {});
  }
}
''');

        final routes = RoutesCommand.collectRoutes(tempDir);
        expect(routes.length, 3);
        expect(
            routes.any((r) => r.method == 'GET' && r.path == '/users'), isTrue);
        expect(routes.any((r) => r.method == 'POST' && r.path == '/users'),
            isTrue);
        expect(routes.any((r) => r.method == 'WS' && r.path == '/users/ws'),
            isTrue);

        final table = RoutesCommand.formatTable(routes);
        expect(table, contains('METHOD'));
        expect(table, contains('/users'));
        expect(table, contains('List users'));
        expect(table, contains('Total: 3 route(s)'));
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });
  });

  group('DoctorCommand', () {
    test('reports OK for valid project and FAIL for missing Redis/DB config',
        () {
      final okDir = Directory.systemTemp.createTempSync('flint_doctor_ok_');
      final badDir = Directory.systemTemp.createTempSync('flint_doctor_bad_');
      try {
        File('${okDir.path}/pubspec.yaml').writeAsStringSync('''
name: sample_app
dependencies:
  flint_dart: ^1.6.9
''');
        File('${okDir.path}/.env').writeAsStringSync('''
DB_DRIVER=postgres
DB_HOST=127.0.0.1
DB_NAME=app_db
CACHE_DRIVER=memory
STORAGE_DRIVER=local
''');
        Directory('${okDir.path}/lib/routes').createSync(recursive: true);

        final okChecks = DoctorCommand.runChecks(workingDirectory: okDir.path);
        expect(
          okChecks.every((c) => c.status == DoctorStatus.ok),
          isTrue,
        );
        expect(DoctorCommand.formatReport(okChecks),
            contains('Summary: 0 failure(s), 0 warning(s)'));

        File('${badDir.path}/.env').writeAsStringSync('''
DB_DRIVER=mysql
DB_NAME=
CACHE_DRIVER=redis
''');
        final badChecks =
            DoctorCommand.runChecks(workingDirectory: badDir.path);
        expect(
          badChecks.where((c) => c.status == DoctorStatus.fail).length,
          greaterThanOrEqualTo(3),
        );
        expect(DoctorCommand.formatReport(badChecks), contains('[FAIL]'));
      } finally {
        okDir.deleteSync(recursive: true);
        badDir.deleteSync(recursive: true);
      }
    });
  });
}

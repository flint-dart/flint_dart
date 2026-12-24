import 'dart:io';

import 'package:flint_dart/src/cli/commands.dart';

/// Status of an individual `flint doctor` diagnostic check.
enum DoctorStatus { ok, warn, fail }

/// Result of a single diagnostic check in [DoctorCommand].
class DoctorCheck {
  final String name;
  final DoctorStatus status;
  final String message;

  const DoctorCheck({
    required this.name,
    required this.status,
    required this.message,
  });
}

/// Validates project configuration (`.env`, `pubspec.yaml`, DB, cache/Redis,
/// storage, and routes) before running or deploying a Flint app.
class DoctorCommand extends FlintCommand {
  DoctorCommand()
      : super(
          'doctor',
          'Checks .env, database, cache, storage, and project setup',
        );

  @override
  Future<void> execute(List<String> args) async {
    var dir = '.';
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg.startsWith('--dir=')) {
        dir = arg.substring('--dir='.length);
      } else if (arg == '--dir' && i + 1 < args.length) {
        dir = args[++i];
      }
    }

    final checks = runChecks(workingDirectory: dir);
    stdout.writeln(formatReport(checks));
    if (checks.any((c) => c.status == DoctorStatus.fail)) {
      exitCode = 1;
    }
  }

  /// Runs offline configuration and workspace diagnostics in [workingDirectory].
  static List<DoctorCheck> runChecks({String workingDirectory = '.'}) {
    final checks = <DoctorCheck>[];
    final sep = Platform.pathSeparator;
    String joinPath(String rel) =>
        workingDirectory == '.' ? rel : '$workingDirectory$sep$rel';

    // 1. pubspec.yaml
    final pubspecFile = File(joinPath('pubspec.yaml'));
    if (!pubspecFile.existsSync()) {
      checks.add(const DoctorCheck(
        name: 'pubspec',
        status: DoctorStatus.fail,
        message: 'pubspec.yaml not found in working directory.',
      ));
    } else {
      final content = pubspecFile.readAsStringSync();
      final hasFlint = content.contains('flint_dart');
      checks.add(DoctorCheck(
        name: 'pubspec',
        status: hasFlint ? DoctorStatus.ok : DoctorStatus.warn,
        message: hasFlint
            ? 'pubspec.yaml found (flint_dart dependency present).'
            : 'pubspec.yaml found, but flint_dart dependency was not detected.',
      ));
    }

    // 2. .env file & parsed values
    final envFile = File(joinPath('.env'));
    final envValues = <String, String>{};
    if (!envFile.existsSync()) {
      checks.add(const DoctorCheck(
        name: 'env',
        status: DoctorStatus.warn,
        message: '.env file not found (using process environment/defaults).',
      ));
    } else {
      envValues.addAll(_parseEnvLines(envFile.readAsLinesSync()));
      checks.add(DoctorCheck(
        name: 'env',
        status: DoctorStatus.ok,
        message: '.env loaded (${envValues.length} key(s)).',
      ));
    }

    String? envValue(String key) => envValues[key] ?? Platform.environment[key];

    // 3. Database config
    final dbDriver = (envValue('DB_DRIVER') ?? '').trim().toLowerCase();
    final dbHost = envValue('DB_HOST');
    final dbName = envValue('DB_NAME');
    if (dbDriver.isEmpty && dbHost == null && dbName == null) {
      checks.add(const DoctorCheck(
        name: 'database',
        status: DoctorStatus.warn,
        message: 'DB_DRIVER/DB_HOST/DB_NAME not configured.',
      ));
    } else if (dbDriver != 'mysql' && dbDriver != 'postgres') {
      checks.add(DoctorCheck(
        name: 'database',
        status: DoctorStatus.fail,
        message:
            'Unsupported or missing DB_DRIVER ("$dbDriver"); expected mysql or postgres.',
      ));
    } else if ((dbName ?? '').trim().isEmpty) {
      checks.add(DoctorCheck(
        name: 'database',
        status: DoctorStatus.fail,
        message: 'DB_DRIVER=$dbDriver is set, but DB_NAME is empty.',
      ));
    } else {
      checks.add(DoctorCheck(
        name: 'database',
        status: DoctorStatus.ok,
        message: 'DB_DRIVER=$dbDriver, DB_NAME=$dbName.',
      ));
    }

    // 4. Cache / Redis config
    final cacheDriver =
        (envValue('CACHE_DRIVER') ?? 'memory').trim().toLowerCase();
    if (cacheDriver == 'redis') {
      final hasRedis = (envValue('REDIS_URL') ?? '').isNotEmpty ||
          (envValue('REDIS_HOST') ?? '').isNotEmpty;
      checks.add(DoctorCheck(
        name: 'cache',
        status: hasRedis ? DoctorStatus.ok : DoctorStatus.fail,
        message: hasRedis
            ? 'CACHE_DRIVER=redis configured.'
            : 'CACHE_DRIVER=redis requires REDIS_URL or REDIS_HOST.',
      ));
    } else if (cacheDriver == 'memory' || cacheDriver == 'file') {
      checks.add(DoctorCheck(
        name: 'cache',
        status: DoctorStatus.ok,
        message: 'CACHE_DRIVER=$cacheDriver.',
      ));
    } else {
      checks.add(DoctorCheck(
        name: 'cache',
        status: DoctorStatus.fail,
        message:
            'Unsupported CACHE_DRIVER="$cacheDriver" (use memory, file, or redis).',
      ));
    }

    // 5. Storage config
    final storageDriver =
        (envValue('STORAGE_DRIVER') ?? 'local').trim().toLowerCase();
    if (storageDriver == 's3' || storageDriver == 'minio') {
      final bucket = envValue('S3_BUCKET') ?? envValue('MINIO_BUCKET') ?? '';
      final endpoint =
          envValue('S3_ENDPOINT') ?? envValue('MINIO_ENDPOINT') ?? '';
      final ok =
          bucket.isNotEmpty && (storageDriver == 's3' || endpoint.isNotEmpty);
      checks.add(DoctorCheck(
        name: 'storage',
        status: ok ? DoctorStatus.ok : DoctorStatus.fail,
        message: ok
            ? 'STORAGE_DRIVER=$storageDriver (bucket=$bucket).'
            : 'STORAGE_DRIVER=$storageDriver is missing bucket/endpoint env vars.',
      ));
    } else if (storageDriver == 'local') {
      checks.add(const DoctorCheck(
        name: 'storage',
        status: DoctorStatus.ok,
        message: 'STORAGE_DRIVER=local.',
      ));
    } else {
      checks.add(DoctorCheck(
        name: 'storage',
        status: DoctorStatus.fail,
        message: 'Unsupported STORAGE_DRIVER="$storageDriver".',
      ));
    }

    // 6. Routes directory
    final routesDir = Directory(joinPath('lib/routes'));
    checks.add(DoctorCheck(
      name: 'routes',
      status: routesDir.existsSync() ? DoctorStatus.ok : DoctorStatus.warn,
      message: routesDir.existsSync()
          ? 'lib/routes directory found.'
          : 'lib/routes directory not found.',
    ));

    return checks;
  }

  static Map<String, String> _parseEnvLines(List<String> lines) {
    final map = <String, String>{};
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final key = line.substring(0, eq).trim();
      var value = line.substring(eq + 1).trim();
      if ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'"))) {
        if (value.length >= 2) {
          value = value.substring(1, value.length - 1);
        }
      }
      map[key] = value;
    }
    return map;
  }

  /// Formats [checks] as a human-readable diagnostic report.
  static String formatReport(List<DoctorCheck> checks) {
    final buf = StringBuffer('Flint Doctor Report\n-------------------\n');
    for (final check in checks) {
      final badge = switch (check.status) {
        DoctorStatus.ok => '[OK]  ',
        DoctorStatus.warn => '[WARN]',
        DoctorStatus.fail => '[FAIL]',
      };
      buf.writeln('$badge ${check.name}: ${check.message}');
    }
    final fails = checks.where((c) => c.status == DoctorStatus.fail).length;
    final warns = checks.where((c) => c.status == DoctorStatus.warn).length;
    buf.write('Summary: $fails failure(s), $warns warning(s)');
    return buf.toString();
  }
}

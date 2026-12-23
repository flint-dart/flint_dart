import 'dart:convert';
import 'dart:io';

import 'package:flint_dart/logs.dart';
import 'package:flint_dart/src/cli/commands.dart';
import 'package:flint_dart/src/swagger_gen/route_parser.dart';
import 'package:flint_dart/src/swagger_gen/swagger_generator.dart';

/// Parsed summary of a single route for `flint routes`.
class RouteSummary {
  final String method;
  final String path;
  final String summary;

  const RouteSummary({
    required this.method,
    required this.path,
    this.summary = '',
  });

  Map<String, String> toJson() => {
        'method': method,
        'path': path,
        if (summary.isNotEmpty) 'summary': summary,
      };
}

/// Prints a table (or JSON) of all HTTP and WebSocket routes in `lib/routes`.
class RoutesCommand extends FlintCommand {
  RoutesCommand()
      : super('routes', 'Lists all HTTP and WebSocket routes in lib/routes');

  @override
  Future<void> execute(List<String> args) async {
    var dirPath = 'lib/routes';
    var asJson = false;
    String? methodFilter;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--json') {
        asJson = true;
      } else if (arg.startsWith('--dir=')) {
        dirPath = arg.substring('--dir='.length);
      } else if (arg == '--dir' && i + 1 < args.length) {
        dirPath = args[++i];
      } else if (arg.startsWith('--method=')) {
        methodFilter = arg.substring('--method='.length).trim().toUpperCase();
      } else if (arg == '--method' && i + 1 < args.length) {
        methodFilter = args[++i].trim().toUpperCase();
      }
    }

    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      Log.warning('No routes directory found at "$dirPath".');
      return;
    }

    var routes = collectRoutes(dir);
    if (methodFilter != null && methodFilter.isNotEmpty) {
      routes = routes
          .where((r) => r.method.toUpperCase() == methodFilter)
          .toList();
    }

    if (asJson) {
      stdout.writeln(
        const JsonEncoder.withIndent('  ')
            .convert(routes.map((r) => r.toJson()).toList()),
      );
      return;
    }

    stdout.writeln(formatTable(routes));
  }

  /// Parses all `.dart` files under [routesDir] and returns sorted routes.
  static List<RouteSummary> collectRoutes(Directory routesDir) {
    if (!routesDir.existsSync()) return const [];

    final files = routesDir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

    final parser = RouteParser();
    final generator = SwaggerGenerator();

    for (final file in files) {
      parser.parseFile(file.readAsLinesSync(), generator);
    }

    final collected = <RouteSummary>[];
    for (final pathEntry in generator.paths.entries) {
      final path = pathEntry.key;
      final ops = pathEntry.value;
      if (ops is! Map) continue;

      for (final opEntry in ops.entries) {
        final rawMethod = opEntry.key.toString();
        final method = rawMethod == 'x-flint-query'
            ? 'QUERY'
            : rawMethod.toUpperCase();
        if (method == 'GET' && generator.websocketPaths.containsKey(path)) {
          continue;
        }
        final opMap = opEntry.value is Map ? opEntry.value as Map : const {};
        final summary = (opMap['summary'] ?? '').toString().trim();
        collected.add(
          RouteSummary(method: method, path: path, summary: summary),
        );
      }
    }

    for (final wsEntry in generator.websocketPaths.entries) {
      final opMap = wsEntry.value is Map ? wsEntry.value as Map : const {};
      final summary = (opMap['summary'] ?? '').toString().trim();
      collected.add(
        RouteSummary(method: 'WS', path: wsEntry.key, summary: summary),
      );
    }

    collected.sort((a, b) {
      final pathCmp = a.path.compareTo(b.path);
      return pathCmp != 0 ? pathCmp : a.method.compareTo(b.method);
    });
    return collected;
  }

  /// Formats [routes] as an aligned ASCII table.
  static String formatTable(List<RouteSummary> routes) {
    if (routes.isEmpty) {
      return 'No routes found.';
    }

    var methodWidth = 'METHOD'.length;
    var pathWidth = 'PATH'.length;
    for (final r in routes) {
      if (r.method.length > methodWidth) methodWidth = r.method.length;
      if (r.path.length > pathWidth) pathWidth = r.path.length;
    }

    final buf = StringBuffer();
    buf.writeln(
      '${'METHOD'.padRight(methodWidth)}  ${'PATH'.padRight(pathWidth)}  SUMMARY',
    );
    buf.writeln(
      '${'-' * methodWidth}  ${'-' * pathWidth}  -------',
    );
    for (final r in routes) {
      buf.writeln(
        '${r.method.padRight(methodWidth)}  ${r.path.padRight(pathWidth)}  ${r.summary}',
      );
    }
    buf.write('Total: ${routes.length} route(s)');
    return buf.toString();
  }
}

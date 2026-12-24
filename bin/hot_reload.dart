import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:flint_dart/logs.dart';
import 'package:flint_dart/src/cli/generate_docs_command.dart';
import 'package:flint_dart/src/cli/port_utils.dart';
import 'package:flint_dart/src/cli/web_ui_builder.dart';
import 'package:flint_dart/src/env_parser.dart';
import 'package:flint_dart/src/template_engine/template.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

Process? server;
Timer? _debounce;
HttpClient? _httpClient;
int _serverPort = FlintEnv.getInt('PORT', 3001);
FlintWebUiBuild? _webBuild;
Future<void>? _restartFuture;
bool _restartAgain = false;
Future<void>? _uiBuildFuture;
bool _uiBuildAgain = false;

bool get _verboseHotReload {
  final value =
      Platform.environment['FLINT_HOT_RELOAD_VERBOSE']?.toLowerCase().trim();
  return value == '1' || value == 'true' || value == 'yes';
}

void _logVerbose(String message) {
  if (_verboseHotReload) Log.debug(message);
}

bool get _initialUiBuildDisabled {
  final value =
      Platform.environment['FLINT_INITIAL_UI_BUILD']?.toLowerCase().trim();
  return value == '0' || value == 'false' || value == 'no';
}

Duration get _serverStartupTimeout {
  final configured =
      Platform.environment['FLINT_HOT_RELOAD_STARTUP_SECONDS']?.trim();
  final seconds = configured == null ? null : int.tryParse(configured);
  return Duration(seconds: seconds != null && seconds > 0 ? seconds : 120);
}

int? extractServerWorkerPortFromLog(String line) {
  final match = RegExp(
    r'Server Worker running on http://localhost:(\d+)',
  ).firstMatch(line);
  return match == null ? null : int.tryParse(match.group(1)!);
}

Future<bool> _isServerListening(int port) async {
  return isPortListening(port);
}

Future<bool> _waitForServerStopped(
  int port, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  return waitForPortStopped(port, timeout: timeout);
}

Future<bool> _forceStopListenersOnPort(int port) async {
  return forceStopListenersOnPort(
    port,
    onVerbose: (message) => _logVerbose('[HOT-RELOAD] $message'),
    onWarning: (message) => Log.debug('[HOT-RELOAD] $message'),
  );
}

Future<void> _killProcessTree(Process process) async {
  if (Platform.isWindows) {
    await Process.run(
      'taskkill',
      ['/PID', process.pid.toString(), '/T', '/F'],
      runInShell: true,
    );
    return;
  }

  process.kill(ProcessSignal.sigint);
}

Future<bool> _notifyServerHotReload(
  String sourceName,
  String htmlContent,
  int port, {
  String event = 'flint:reload',
  String? message,
}) async {
  try {
    _httpClient ??= HttpClient();

    final request = await _httpClient!.postUrl(
      Uri.parse('http://localhost:$port/_flint/internal/hot-reload'),
    );

    request.headers.contentType = ContentType.json;
    request.headers.add('X-Flint-Hot-Reload', 'true');

    final body = jsonEncode({
      'template': sourceName,
      'html': htmlContent,
      'timestamp': DateTime.now().toIso8601String(),
      'source': sourceName,
      'event': event,
      if (message != null) 'message': message,
    });

    request.write(body);
    final response = await request.close();
    return response.statusCode == 200;
  } catch (_) {
    return false;
  }
}

Future<bool> startServer() async {
  if (await _isServerListening(_serverPort)) {
    _logVerbose(
      '[HOT-RELOAD] Port $_serverPort is already in use. Force stopping listener...',
    );
    final stopped = await _forceStopListenersOnPort(_serverPort);
    if (!stopped && !await _waitForServerStopped(_serverPort)) {
      _logVerbose(
        '[HOT-RELOAD] Port $_serverPort is still busy; server start skipped.',
      );
      return false;
    }
  }

  _logVerbose('[HOT-RELOAD] Starting server...');
  int? announcedPort;
  final currentFlavor =
      (FlintEnv.flavor != 'default' && FlintEnv.flavor.isNotEmpty)
          ? FlintEnv.flavor
          : (Platform.environment['APP_FLAVOR'] ??
              Platform.environment['FLAVOR'] ??
              '');

  server = await Process.start(
    'dart',
    [
      'run',
      'lib/main.dart',
      if (currentFlavor.isNotEmpty) '--flavor=$currentFlavor',
      _serverPort.toString(),
    ],
    environment: {
      'FLINT_HOT': '1',
      'PORT': _serverPort.toString(),
      if (currentFlavor.isNotEmpty) 'APP_FLAVOR': currentFlavor,
      if (currentFlavor.isNotEmpty) 'FLAVOR': currentFlavor,
    },
  );

  void pipeOutput(Stream<List<int>> stream) {
    stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      stdout.writeln(line);
      final port = extractServerWorkerPortFromLog(line);
      if (port != null) announcedPort = port;
    });
  }

  pipeOutput(server!.stdout);
  pipeOutput(server!.stderr);

  final exitCode = await server!.exitCode.timeout(
    const Duration(seconds: 2),
    onTimeout: () => -1,
  );

  if (exitCode != -1) {
    Log.warning('[HOT-RELOAD] Server failed to start: $exitCode');
    return false;
  }

  final listeningPort = await _waitForStartedServerPort(
    expectedPort: _serverPort,
    announcedPort: () => announcedPort,
    timeout: _serverStartupTimeout,
  );
  if (listeningPort == null) {
    Log.warning(
      '[HOT-RELOAD] Server process started but port $_serverPort is not reachable.',
    );
    await _killProcessTree(server!);
    return false;
  }

  if (listeningPort != _serverPort) {
    _logVerbose(
      '[HOT-RELOAD] Worker is listening on port $listeningPort; updating watcher port from $_serverPort.',
    );
    _serverPort = listeningPort;
  }

  _logVerbose('[HOT-RELOAD] Server started on http://localhost:$_serverPort');
  return true;
}

Future<int?> _waitForStartedServerPort({
  required int expectedPort,
  required int? Function() announcedPort,
  Duration timeout = const Duration(seconds: 45),
}) async {
  final deadline = DateTime.now().add(timeout);
  var delayMs = 30;
  while (DateTime.now().isBefore(deadline)) {
    if (await _isServerListening(expectedPort)) return expectedPort;

    final workerPort = announcedPort();
    if (workerPort != null && await _isServerListening(workerPort)) {
      return workerPort;
    }

    await Future.delayed(Duration(milliseconds: delayMs));
    if (delayMs < 150) delayMs = (delayMs * 1.5).round();
  }

  return null;
}

Future<void> _triggerBrowserReload(
  int port, {
  required String sourceName,
  bool restartServerIfUnavailable = true,
}) async {
  var notified = await _notifyServerHotReload(sourceName, '', port);
  if (!notified && restartServerIfUnavailable) {
    Log.debug(
      '[HOT-RELOAD] Server reload endpoint is not reachable. Restarting server...',
    );
    await restartServer();
    notified = await _notifyServerHotReload(sourceName, '', port);
  }
  if (!notified) {
    Log.debug('[HOT-RELOAD] Browser reload skipped; server is still down.');
  }
}

Future<void> _triggerBrowserBuildStart(
  int port, {
  required String sourceName,
}) async {
  final notified = await _notifyServerHotReload(
    sourceName,
    '',
    port,
    event: 'flint:building',
    message: 'Rebuilding Flint UI...',
  );
  if (!notified && !await _isServerListening(port)) {
    Log.debug(
      '[HOT-RELOAD] Build notice skipped because server is not listening.',
    );
  }
}

Future<void> restartServer() async {
  if (_restartFuture != null) {
    _restartAgain = true;
    return _restartFuture;
  }

  _restartFuture = _restartServerOnce();
  try {
    await _restartFuture;
  } finally {
    _restartFuture = null;
  }

  if (_restartAgain) {
    _restartAgain = false;
    await restartServer();
  }
}

Future<void> _restartServerOnce() async {
  if (server != null) {
    Log.debug('[HOT-RELOAD] Stopping old server...');
    await _killProcessTree(server!);
    try {
      await server!.exitCode.timeout(const Duration(seconds: 5));
    } catch (_) {
      Log.debug('[HOT-RELOAD] Old server did not exit cleanly.');
    }
    server = null;

    if (!await _waitForServerStopped(_serverPort)) {
      Log.debug(
        '[HOT-RELOAD] Old server is still holding port $_serverPort.',
      );
      return;
    }
  }

  final started = await startServer();
  if (!started) {
    return;
  }
  await generateSwaggerDocs();
}

Future<void> generateSwaggerDocs() async {
  await GenerateDocsCommand().execute([]);
}

void watchFiles(int serverPort) {
  final libWatcher = DirectoryWatcher('lib');
  final envWatcher = FileWatcher('.env');
  final uiWatcher = _watchDirectoryIfPresent(_webBuild?.uiDir.path);
  final webWatcher = _watchDirectoryIfPresent(_webBuild?.webDir.path);
  final Map<String, DateTime> lastModified = {};

  Future<void> onEvent(WatchEvent event) async {
    final ext = p.extension(event.path);
    final isEnvFile = p.basename(event.path) == '.env';
    final isTemplate = ext == '.flint.html' || ext == '.html';
    final isServerCode = ext == '.dart' || isEnvFile;
    final isUiSource = _webBuild != null &&
        _isWithin(_webBuild!.uiDir.path, event.path) &&
        (ext == '.dart' || p.basename(event.path) == 'tailwind.css');
    final isWebAsset =
        _webBuild != null && isHotReloadWebAsset(_webBuild!, event.path);

    if (!isTemplate && !isServerCode && !isUiSource && !isWebAsset) return;
    if (event.type == ChangeType.REMOVE && !isEnvFile) return;

    final now = DateTime.now();
    final last = lastModified[event.path];
    if (last != null && now.difference(last).inMilliseconds < 100) {
      return;
    }
    lastModified[event.path] = now;

    if (isUiSource) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 150), () async {
        await _queueFlintUiRebuild(event.path, serverPort);
      });
      return;
    }

    if (isWebAsset) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 100), () async {
        try {
          Log.debug('[HOT-RELOAD] Web asset changed: ${event.path}');
          await _triggerBrowserReload(
            serverPort,
            sourceName: 'web_asset:${p.basename(event.path)}',
            restartServerIfUnavailable: false,
          );
        } catch (e, stack) {
          Log.error(
            '[HOT-RELOAD] Error reloading web asset',
            error: e,
            stackTrace: stack,
          );
        }
      });
      return;
    }

    if (isTemplate) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 100), () async {
        try {
          final templateName = templateNameForHotReload(event.path);

          // Render the exact file that triggered the event. Logical template
          // resolution is rooted in lib/views and cannot resolve valid
          // templates stored elsewhere, such as lib/mail/views.
          final htmlContent = TemplateEngine().render(event.path);
          Log.debug('[HOT-RELOAD] Template changed: $templateName');
          Log.debug('[HOT-RELOAD] File: ${event.path}');

          await _notifyServerHotReload(templateName, htmlContent, serverPort);
        } catch (e, stack) {
          Log.error(
            '[HOT-RELOAD] Error processing template',
            error: e,
            stackTrace: stack,
          );
        }
      });
      return;
    }

    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      Log.debug('[HOT-RELOAD] Restarting server...');
      await restartServer();
    });
  }

  libWatcher.events.listen(onEvent);
  envWatcher.events.listen(onEvent);
  uiWatcher?.events.listen(onEvent);
  webWatcher?.events.listen(onEvent);
}

String templateNameForHotReload(String filePath) {
  final absolute = p.normalize(p.absolute(filePath));
  final viewsRoot = p.normalize(p.absolute(p.join('lib', 'views')));
  final libRoot = p.normalize(p.absolute('lib'));
  final root = _isWithin(viewsRoot, absolute) ? viewsRoot : libRoot;
  final relative = p.relative(absolute, from: root);
  final withoutExtension = relative.replaceFirst(
    RegExp(r'(?:\.flint)?\.html$'),
    '',
  );
  return p.split(withoutExtension).where((part) => part != '..').join('.');
}

Future<void> _queueFlintUiRebuild(String filePath, int serverPort) async {
  if (_uiBuildFuture != null) {
    _uiBuildAgain = true;
    _logVerbose(
        '[HOT-RELOAD] Flint UI rebuild already running; queued another rebuild.');
    return _uiBuildFuture;
  }

  do {
    _uiBuildAgain = false;
    _uiBuildFuture = _rebuildFlintUi(filePath, serverPort);
    try {
      await _uiBuildFuture;
    } finally {
      _uiBuildFuture = null;
    }
  } while (_uiBuildAgain);
}

Future<void> _rebuildFlintUi(String filePath, int serverPort) async {
  try {
    Log.info('Rebuilding Flint UI...');
    if (_webBuild != null) {
      await _triggerBrowserBuildStart(
        serverPort,
        sourceName: 'flint_ui:${p.basename(filePath)}',
      );
      final rebuiltPage = await _compileChangedUiSource(filePath);
      if (rebuiltPage == null) {
        await FlintWebUiBuilder.compileDefault(_webBuild!);
      }
      await _triggerBrowserReload(
        serverPort,
        sourceName: rebuiltPage == null
            ? 'flint_ui:${p.basename(filePath)}'
            : 'flint_ui:page:$rebuiltPage',
      );
      Log.info('Done rebuilding Flint UI.');
    }
  } catch (e, stack) {
    await _notifyServerHotReload(
      'flint_ui:${p.basename(filePath)}',
      '',
      serverPort,
      event: 'flint:error',
      message: 'Flint UI build failed. Check the terminal.',
    );
    Log.error(
      '[HOT-RELOAD] Error rebuilding Flint UI',
      error: e,
      stackTrace: stack,
    );
  }
}

Future<String?> _compileChangedUiSource(String filePath) async {
  final build = _webBuild;
  if (build == null) return null;

  if (p.basename(filePath) == 'tailwind.css') return null;
  if (p.equals(p.normalize(filePath), p.normalize(build.entry.path))) {
    return null;
  }

  final config = FlintWebUiBuilder.discoverPageBundleConfig(build);
  if (config == null || config.pageTargets.isEmpty) return null;

  final changedImport = _packageImportForSource(filePath);
  final stem = p.basenameWithoutExtension(filePath).toLowerCase();
  final affectedPages = <String>{};

  // 1. Exact match on target import or filename stem
  for (final entry in config.pageTargets.entries) {
    final targetUri = entry.value.importUri.toLowerCase();
    final matchesImport =
        changedImport != null && entry.value.importUri == changedImport;
    final matchesStem =
        targetUri.contains('/$stem.dart') || targetUri.endsWith('/$stem');

    if (matchesImport || matchesStem) {
      affectedPages.add(entry.key);
    }
  }

  // 2. Section / Component naming prefix heuristic:
  // e.g. login_section.dart -> matches login_page.dart -> "Login"
  if (affectedPages.isEmpty) {
    final cleanStem = stem.replaceAll(
      RegExp(
          r'_(section|form|component|modal|view|card|item|table|header|footer|hero)$'),
      '',
    );
    if (cleanStem != stem) {
      for (final entry in config.pageTargets.entries) {
        final targetUri = entry.value.importUri.toLowerCase();
        if (targetUri.contains('/${cleanStem}_page.dart') ||
            targetUri.contains('/$cleanStem.dart') ||
            targetUri.endsWith('/$cleanStem')) {
          affectedPages.add(entry.key);
        }
      }
    }
  }

  // 3. Inspect page files to find ALL pages directly importing the changed file
  if (affectedPages.isEmpty) {
    final fileBase = p.basename(filePath);
    final libRoot = p.absolute('lib');
    for (final entry in config.pageTargets.entries) {
      final targetUri = entry.value.importUri;
      String? pagePath;
      if (targetUri.startsWith('package:')) {
        final parts = targetUri.substring('package:'.length).split('/');
        if (parts.length > 1) {
          pagePath = p.joinAll([libRoot, ...parts.skip(1)]);
        }
      }
      if (pagePath != null) {
        final pageFile = File(pagePath);
        if (pageFile.existsSync()) {
          try {
            final content = pageFile.readAsStringSync();
            if (content.contains(fileBase) ||
                content.contains(stem) ||
                (changedImport != null && content.contains(changedImport))) {
              affectedPages.add(entry.key);
            }
          } catch (_) {}
        }
      }
    }
  }

  // 4. Transitive / recursive dependency graph search:
  // If not directly found on the page file, crawl upward through intermediate imports
  // (e.g. button.dart -> auth_form.dart -> login_page.dart -> "Login")
  if (affectedPages.isEmpty) {
    final candidateFiles = <String>{p.normalize(p.absolute(filePath))};
    final checkedFiles = <String>{};
    final matchedTargetPaths = <String, String>{}; // filePath -> componentName

    final libRoot = p.normalize(p.absolute('lib'));
    for (final entry in config.pageTargets.entries) {
      final targetUri = entry.value.importUri;
      if (targetUri.startsWith('package:')) {
        final parts = targetUri.substring('package:'.length).split('/');
        if (parts.length > 1) {
          final targetPath =
              p.normalize(p.joinAll([libRoot, ...parts.skip(1)]));
          matchedTargetPaths[targetPath] = entry.key;
        }
      }
    }

    var currentCandidates = Set<String>.from(candidateFiles);
    for (var depth = 0; depth < 4 && currentCandidates.isNotEmpty; depth++) {
      final nextCandidates = <String>{};
      final allDartFiles = Directory(libRoot).existsSync()
          ? Directory(libRoot)
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))
              .toList()
          : <File>[];

      for (final candidate in currentCandidates) {
        checkedFiles.add(candidate);
        final candBase = p.basename(candidate);
        final candStem = p.basenameWithoutExtension(candidate).toLowerCase();
        final candImport = _packageImportForSource(candidate);

        for (final dartFile in allDartFiles) {
          final normPath = p.normalize(dartFile.path);
          if (checkedFiles.contains(normPath)) continue;

          try {
            final content = dartFile.readAsStringSync();
            final matches = content.contains(candBase) ||
                content.contains('/$candStem.dart') ||
                (candImport != null && content.contains(candImport));

            if (matches) {
              if (matchedTargetPaths.containsKey(normPath)) {
                affectedPages.add(matchedTargetPaths[normPath]!);
              } else {
                nextCandidates.add(normPath);
              }
            }
          } catch (_) {}
        }
      }
      currentCandidates = nextCandidates;
    }
  }

  if (affectedPages.isNotEmpty) {
    Log.info(
      '[HOT-RELOAD] Incremental rebuild for page bundle(s): ${affectedPages.join(", ")}',
    );
    await FlintWebUiBuilder.compilePageBundles(build, onlyPages: affectedPages);
    return affectedPages.first;
  }

  return null;
}

String? _packageImportForSource(String filePath) {
  final packageName = _readPackageName();
  if (packageName == null) return null;

  final absolute = p.normalize(p.absolute(filePath));
  final libRoot = p.normalize(p.absolute('lib'));
  if (!_isWithin(libRoot, absolute)) return null;

  final relative = p.relative(absolute, from: libRoot);
  return 'package:$packageName/${p.split(relative).join('/')}';
}

String? _readPackageName() {
  final pubspec = File('pubspec.yaml');
  if (!pubspec.existsSync()) return null;

  for (final rawLine in pubspec.readAsLinesSync()) {
    final line = rawLine.trim();
    if (line.startsWith('name:')) {
      final name = line.substring(5).trim();
      return name.isEmpty ? null : name;
    }
  }
  return null;
}

DirectoryWatcher? _watchDirectoryIfPresent(String? path) {
  if (path == null) return null;
  final dir = Directory(path);
  if (!dir.existsSync()) return null;
  return DirectoryWatcher(path);
}

bool _isWithin(String rootPath, String filePath) {
  final normalizedRoot = p.normalize(p.absolute(rootPath));
  final normalizedFile = p.normalize(p.absolute(filePath));
  return p.isWithin(normalizedRoot, normalizedFile) ||
      p.equals(normalizedRoot, normalizedFile);
}

Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption(
      'port',
      abbr: 'p',
      defaultsTo: FlintEnv.getInt('PORT', 3001).toString(),
    )
    ..addOption('flavor')
    ..addFlag('help', abbr: 'h', negatable: false);

  final results = parser.parse(args);
  if (results['help'] == true) {
    Log.debug(
        'Usage: dart run flint_dart:hot_reload [--port <port>] [--flavor <flavor>]');
    return;
  }
  final flavorOpt = results['flavor'] as String?;
  if (flavorOpt != null && flavorOpt.isNotEmpty) {
    FlintEnv.setFlavor(flavorOpt);
  }
  _serverPort = int.tryParse(results['port']) ?? 3000;
  _webBuild = FlintWebUiBuilder.resolve();

  _logVerbose('[HOT-RELOAD] Flint watcher started');
  _logVerbose('[HOT-RELOAD] Watching: lib/');
  _logVerbose('[HOT-RELOAD] Watching: .env');
  if (_webBuild != null) {
    _logVerbose('[HOT-RELOAD] Watching: ${_webBuild!.uiDir.path}');
    _logVerbose('[HOT-RELOAD] Watching: ${_webBuild!.webDir.path}');
  }
  _logVerbose('[HOT-RELOAD] Debounce: 300ms templates, 500ms server code');
  _logVerbose(
    '[HOT-RELOAD] Endpoint: http://localhost:$_serverPort/_flint/internal/hot-reload',
  );

  await restartServer();

  if (_webBuild != null &&
      !_initialUiBuildDisabled &&
      await _isServerListening(_serverPort)) {
    if (FlintWebUiBuilder.isUpToDate(_webBuild!)) {
      Log.info(
          '[HOT-RELOAD] Flint Web UI is up to date. Skipping initial build.');
    } else {
      try {
        Log.info('[HOT-RELOAD] Building Flint Web UI...');
        await FlintWebUiBuilder.compileDefault(_webBuild!);
        await _triggerBrowserReload(
          _serverPort,
          sourceName: 'flint_ui:initial',
        );
      } catch (e, stack) {
        await _notifyServerHotReload(
          'flint_ui:initial',
          '',
          _serverPort,
          event: 'flint:error',
          message: 'Flint UI build failed. Check the terminal.',
        );
        Log.error(
          '[HOT-RELOAD] Error rebuilding Flint UI',
          error: e,
          stackTrace: stack,
        );
      }
    }
  } else if (_webBuild != null) {
    _logVerbose(
      '[HOT-RELOAD] Initial Flint UI build skipped. Save a UI file to rebuild, or run `flint web --build-only` for a full build.',
    );
  }

  watchFiles(_serverPort);

  await Future.delayed(const Duration(days: 365));
}

bool isHotReloadWebAsset(FlintWebUiBuild build, String filePath) {
  final ext = p.extension(filePath);
  if (!_isWithin(build.webDir.path, filePath)) return false;
  if (_isWithin(p.join(build.webDir.path, 'uploads'), filePath)) return false;
  if (_isGeneratedFlintUiAsset(build, filePath)) return false;
  if (ext == '.deps' || ext == '.map') return false;
  return true;
}

bool _isGeneratedFlintUiAsset(FlintWebUiBuild build, String filePath) {
  final jsOutDir = p.dirname(build.jsOut);
  if (_isWithin(jsOutDir, filePath)) return true;

  final cssOut = build.cssOut;
  if (cssOut != null) {
    final cssOutDir = p.dirname(cssOut);
    if (_isWithin(cssOutDir, filePath)) return true;
  }

  final normalizedFile = p.normalize(p.absolute(filePath));
  final serviceWorkerPath = p.normalize(
    p.absolute(p.join(build.webDir.path, 'flint-sw.js')),
  );
  return normalizedFile == serviceWorkerPath ||
      normalizedFile == '$serviceWorkerPath.gz' ||
      normalizedFile == '$serviceWorkerPath.br';
}

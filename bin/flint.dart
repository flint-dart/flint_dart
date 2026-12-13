import 'flint_dart.dart' as cli;

/// `flint` executable entry.
///
/// `dart run flint_dart:flint …` resolves `bin/flint.dart`; the CLI itself
/// lives in `bin/flint_dart.dart`, so this shim keeps both names working.
void main(List<String> args) {
  cli.main(args);
}

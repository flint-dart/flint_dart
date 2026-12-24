import 'package:flint_dart/flint_ui_server.dart';
import 'package:test/test.dart';

class _ShellWidget extends StatefulComponent {
  @override
  final Object? key;
  final String title;
  final Object child;

  _ShellWidget({this.key, required this.title, required this.child});

  @override
  State<_ShellWidget> createState() => _ShellWidgetState();
}

class _ShellWidgetState extends State<_ShellWidget> {
  bool collapsed = false;
  int initCount = 0;
  final List<String> updatedFromTitles = [];
  bool disposed = false;

  @override
  void initState() {
    initCount++;
  }

  @override
  void didUpdateWidget(_ShellWidget oldWidget) {
    updatedFromTitles.add(oldWidget.title);
  }

  @override
  void dispose() {
    disposed = true;
  }

  void toggleCollapsed() {
    setState(() => collapsed = !collapsed);
  }

  @override
  View build() {
    return div(
      props: {'data-collapsed': collapsed ? 'true' : 'false'},
      children: [
        span(children: [widget.title]),
        widget.child,
      ],
    );
  }
}

void main() {
  group('StatefulWidget and State', () {
    test('renders fresh final fields during SSR and runs initState once', () {
      final widget = _ShellWidget(
        title: 'Service Plans',
        child: span(children: ['Modal closed']),
      );
      final html = const FlintServerRenderer().render(widget);

      expect(html, contains('data-collapsed="false"'));
      expect(html, contains('Service Plans'));
      expect(html, contains('Modal closed'));
      expect((widget.state as _ShellWidgetState).initCount, equals(1));
    });

    test('preserves State while adopting fresh final fields from new widget',
        () {
      var renderCount = 0;
      final first = _ShellWidget(
        title: 'Plans v1',
        child: span(children: ['Closed']),
      );
      first.attach(() => renderCount++);
      first.ensureInitialized();

      final state = first.state as _ShellWidgetState;
      state.toggleCollapsed();
      expect(state.collapsed, isTrue);
      expect(renderCount, equals(1));

      // Simulate parent rebuild creating a brand-new widget with new final fields.
      final second = _ShellWidget(
        title: 'Plans v2',
        child: span(children: ['Modal Open']),
      );
      second.adoptStateFrom(first);
      second.attach(() => renderCount++);
      second.notifyDidUpdateWidget(first);
      second.ensureInitialized();

      // Same State instance is preserved, initState is not re-run, and widget is updated.
      expect(identical(second.state, state), isTrue);
      expect(state.initCount, equals(1));
      expect(state.collapsed, isTrue);
      expect(state.updatedFromTitles, equals(['Plans v1']));

      final html = const FlintServerRenderer().render(second);
      expect(html, contains('data-collapsed="true"'));
      expect(html, contains('Plans v2'));
      expect(html, contains('Modal Open'));

      // Unmounting marks state unmounted and calls dispose().
      second.willUnmount();
      expect(state.mounted, isFalse);
      expect(state.disposed, isTrue);
    });

    test('exposes optional identity key on StatefulComponent', () {
      final unkeyed = _ShellWidget(title: 'A', child: text('a'));
      final keyed = _ShellWidget(title: 'B', child: text('b'), key: 'plan-42');

      expect(unkeyed.key, isNull);
      expect(keyed.key, equals('plan-42'));
    });
  });
}

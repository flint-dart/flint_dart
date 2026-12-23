import '../../component.dart';
import '../../component_props.dart';
import '../../node.dart';
import '../primitives/container.dart';
import '../primitives/text.dart';

/// Catches build/render errors in [builder] or nested child components during
/// SSR and renders a [fallback] view instead of crashing the whole page.
class ErrorBoundary extends StatelessComponent {
  /// Child node rendered when no error occurs (alternative to [builder]).
  final Object? child;

  /// Lazy builder wrapped by this error boundary.
  final Object? Function()? builder;

  /// Fallback builder invoked with the thrown error and stack trace.
  final Object? Function(Object error, StackTrace stackTrace)? fallback;

  /// Optional callback invoked when an error is caught.
  final void Function(Object error, StackTrace stackTrace)? onError;

  ErrorBoundary({
    this.child,
    this.builder,
    this.fallback,
    this.onError,
  });

  /// Builds the fallback node for a caught [error] and [stackTrace].
  FlintNode handleError(Object error, StackTrace stackTrace) {
    onError?.call(error, stackTrace);
    final custom = fallback?.call(error, stackTrace);
    if (custom != null) return toFlintNode(custom);
    return Container(
      props: const {'role': 'alert'},
      child: Text('Something went wrong.'),
    );
  }

  @override
  FlintNode build() {
    try {
      final content = builder != null ? builder!() : child;
      return content == null ? const FlintFragment([]) : toFlintNode(content);
    } catch (error, stackTrace) {
      return handleError(error, stackTrace);
    }
  }
}

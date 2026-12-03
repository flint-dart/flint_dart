import '../../component.dart';
import '../../component_props.dart';
import '../../node.dart';
import '../../style.dart';
import '../actions/button.dart';
import '../icons/icons.dart';
import '../primitives/container.dart';
import '../primitives/row.dart';
import '../shared/theme.dart';
import '../../browser/events_stub.dart'
    if (dart.library.js_interop) '../../browser/events.dart';

/// Modal dialog overlay.
///
/// Implemented the way the Eulogia production apps (eucloudhost, schoolhq,
/// eulogia_ui) build their dialogs: a `StatelessComponent` that stays mounted
/// and switches on [open], composed from the stock `Container`/`Row`/`Button`
/// widgets and theme tokens. Nothing here relies on raw CSS strings, so the
/// dialog inherits the host design system.
///
/// Closed dialogs return an empty fragment, which unmounts the overlay instead
/// of relying on the HTML `hidden` attribute.
class Modal extends StatelessComponent {
  /// Creates a modal dialog controlled by [open].
  Modal({
    required this.open,
    this.title,
    this.child,
    this.children = const [],
    this.actions,
    this.size = 'md',
    this.className,
    this.props = const {},
    this.style = const {},
    this.dartStyle,
    this.onClose,
    this.closeOnBackdrop = true,
  });

  /// Whether the dialog is shown.
  final bool open;

  /// Optional heading rendered in the dialog header.
  final String? title;

  /// Single body node.
  final Object? child;

  /// Additional body nodes appended after [child].
  final List<Object?> children;

  /// Footer actions, usually buttons.
  final Object? actions;

  /// Width preset: `sm`, `md`, `lg`, or `xl`.
  final String size;

  /// Optional class name applied to the overlay.
  final String? className;

  /// Extra overlay props.
  @override
  final Map<String, Object?> props;

  /// Extra overlay styles.
  final Map<String, Object?> style;

  /// Typed overlay styles.
  final DartStyle? dartStyle;

  /// Called when the backdrop or the close button is used.
  final void Function(Object event)? onClose;

  /// Whether clicking the backdrop closes the dialog.
  final bool closeOnBackdrop;

  @override
  View build() {
    if (!open) return const FlintFragment([]);

    final line = ThemeToken.color('line', fallback: Color('#e4e7ec'));
    final panel = ThemeToken.color('panel', fallback: Color('#ffffff'));
    final ink = ThemeToken.color('ink', fallback: Color('#0f172a'));

    return Container(
      props: {
        ...props,
        'role': 'dialog',
        'aria-modal': 'true',
        if (title != null) 'aria-label': title,
        if (onClose != null && closeOnBackdrop)
          'onClick': (Object event) {
            // Only a click on the backdrop itself closes the dialog.
            if (FlintEvent.target(event) == FlintEvent.currentTarget(event)) {
              onClose!(event);
            }
          },
      },
      className: className,
      dartStyle: DartStyle(
        position: Position.fixed,
        top: 0,
        right: 0,
        bottom: 0,
        left: 0,
        zIndex: 1000,
        display: Display.flex,
        alignItems: AlignItems.center,
        justifyContent: JustifyContent.center,
        padding: const EdgeInsets.all(16),
        background: Color('rgba(2, 6, 23, 0.70)'),
        backdropFilter: const StyleFilter('blur(10px)'),
        overflowY: Overflow.auto,
      ).merge(dartStyle),
      style: style,
      child: Container(
        dartStyle: DartStyle(
          width: '100%',
          maxWidth: _modalWidth(size),
          maxHeight: 'min(90vh, 880px)',
          display: Display.flex,
          flexDirection: FlexDirection.column,
          overflow: Overflow.hidden,
          radius: 8,
          border: Border(color: line),
          background: panel,
          color: ink,
          shadow: const Shadow(
            y: 24,
            blur: 56,
            spread: -26,
            color: Color('rgba(0, 0, 0, 0.48)'),
          ),
        ),
        children: [
          if (title != null || onClose != null)
            Row(
              dartStyle: DartStyle(
                minHeight: 58,
                flexShrink: 0,
                alignItems: AlignItems.center,
                justifyContent: JustifyContent.spaceBetween,
                gap: 12,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                borderBottom: Border(color: line),
              ),
              children: [
                if (title != null)
                  FlintElement(
                    'span',
                    props: {
                      'style': DartStyle(
                        color: ink,
                        fontSize: 16,
                        fontWeight: '600',
                      ).toMap(),
                    },
                    children: [FlintText(title!)],
                  ),
                if (onClose != null)
                  Button(
                    props: const {'aria-label': 'Close'},
                    variant: ButtonVariant.ghost,
                    onPressed: onClose,
                    child: Icon(Icons.x, size: 17, color: ink),
                  ),
              ],
            ),
          Container(
            dartStyle: const DartStyle(
              padding: EdgeInsets.all(18),
              overflowY: Overflow.auto,
              flex: 1,
              minHeight: '0',
            ),
            children: normalizeChildren(child, children),
          ),
          if (actions != null)
            Container(
              dartStyle: DartStyle(
                padding: const EdgeInsets.all(18),
                borderTop: Border(color: line),
                flexShrink: 0,
                display: Display.flex,
                justifyContent: JustifyContent.flexEnd,
                gap: 8,
              ),
              child: toFlintNode(actions),
            ),
        ],
      ),
    );
  }
}

String _modalWidth(String size) {
  return switch (size) {
    'sm' => '360px',
    'lg' => '720px',
    'xl' => '960px',
    _ => '520px',
  };
}

import '../../component_props.dart';
import '../../node.dart';
import '../../style.dart';

/// Page header with title, optional description, breadcrumbs, and actions.
class PageHeader extends FlintElement {
  /// Creates a page header for a top-level screen.
  PageHeader({
    required String title,
    String? description,
    Object? breadcrumbs,
    Object? actions,
    bool compact = false,
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'header',
          props: mergeComponentProps(
            props,
            className: className,
            defaultStyle: {
              'display': 'flex',
              'align-items': 'flex-start',
              'justify-content': 'space-between',
              'gap': '16px',
              'margin-bottom': compact ? '14px' : '20px',
            },
            dartStyle: dartStyle,
            style: style,
          ),
          children: [
            FlintElement(
              'div',
              props: const {
                // `min-width: 0` lets the title column shrink so long
                // descriptions wrap instead of pushing the action buttons past
                // the right edge of the viewport (where they cannot be clicked).
                'style': {
                  'display': 'grid',
                  'gap': '6px',
                  'min-width': 0,
                  'flex': '1 1 auto',
                },
              },
              children: [
                if (breadcrumbs != null) toFlintNode(breadcrumbs),
                FlintElement(
                  'h1',
                  props: {
                    'style': {
                      'margin': 0,
                      'font-size': compact ? '20px' : '28px',
                      'line-height': 1.2,
                      'color': 'var(--color-text, inherit)',
                    },
                  },
                  children: normalizeChildren(title, const []),
                ),
                if (description != null)
                  FlintElement(
                    'p',
                    props: {
                      'style': {
                        'margin': 0,
                        'font-size': compact ? '13px' : '14px',
                        'color': 'var(--color-muted, #667085)'
                      },
                    },
                    children: normalizeChildren(description, const []),
                  ),
              ],
            ),
            if (actions != null) toFlintNode(actions),
          ],
        );
}

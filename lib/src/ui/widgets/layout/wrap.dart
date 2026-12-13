import '../../component_props.dart';
import '../../node.dart';
import '../../style.dart';

/// Flex container that wraps child items onto multiple lines.
class Wrap extends FlintElement {
  /// Creates a wrapping flex layout.
  ///
  /// [gap] sets both axes at once. [spacing] sets the horizontal gap between
  /// items on a line, and [runSpacing] sets the vertical gap between lines;
  /// either overrides the matching axis of [gap].
  Wrap({
    Object? child,
    List<Object?> children = const [],
    Object? gap,
    Object? spacing,
    Object? runSpacing,
    AlignItems? alignItems,
    JustifyContent? justifyContent,
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'div',
          props: mergeComponentProps(
            props,
            className: className,
            defaultStyle: {
              'display': 'flex',
              'flex-wrap': cssValue(FlexWrap.wrap, unitlessNumber: true),
              if (gap != null) 'gap': cssValue(gap),
              if (spacing != null) 'column-gap': cssValue(spacing),
              if (runSpacing != null) 'row-gap': cssValue(runSpacing),
              if (alignItems != null) 'align-items': alignItems.css,
              if (justifyContent != null) 'justify-content': justifyContent.css,
            },
            dartStyle: dartStyle,
            style: style,
          ),
          children: normalizeChildren(child, children),
        );
}

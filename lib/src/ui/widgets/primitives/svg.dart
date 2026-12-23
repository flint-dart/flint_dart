import '../../component_props.dart';
import '../../node.dart';
import '../../style.dart';

/// Inline `<svg>` vector graphic element.
class Svg extends FlintElement {
  /// Creates an inline `<svg>` element.
  Svg({
    String viewBox = '0 0 24 24',
    Object? width,
    Object? height,
    String? fill,
    String? stroke,
    Object? strokeWidth,
    String? ariaLabel,
    bool ariaHidden = false,
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
    List<Object?> children = const [],
  }) : super(
          'svg',
          props: mergeComponentProps(
            {
              'xmlns': 'http://www.w3.org/2000/svg',
              'viewBox': viewBox,
              if (width != null) 'width': width.toString(),
              if (height != null) 'height': height.toString(),
              if (fill != null) 'fill': fill,
              if (stroke != null) 'stroke': stroke,
              if (strokeWidth != null) 'stroke-width': strokeWidth.toString(),
              if (ariaLabel != null) 'aria-label': ariaLabel,
              if (ariaHidden) 'aria-hidden': 'true',
              ...props,
            },
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
          children: normalizeChildren(null, children),
        );
}

/// Inline `<path>` element for use inside [Svg].
class SvgPath extends FlintElement {
  /// Creates an SVG `<path>` element with path data [d].
  SvgPath({
    required String d,
    String? fill,
    String? stroke,
    Object? strokeWidth,
    String? strokeLinecap,
    String? strokeLinejoin,
    double? opacity,
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'path',
          props: mergeComponentProps(
            {
              'd': d,
              if (fill != null) 'fill': fill,
              if (stroke != null) 'stroke': stroke,
              if (strokeWidth != null) 'stroke-width': strokeWidth.toString(),
              if (strokeLinecap != null) 'stroke-linecap': strokeLinecap,
              if (strokeLinejoin != null) 'stroke-linejoin': strokeLinejoin,
              if (opacity != null) 'opacity': opacity.toString(),
              ...props,
            },
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
        );
}

/// Inline `<circle>` element for use inside [Svg].
class SvgCircle extends FlintElement {
  /// Creates an SVG `<circle>` element.
  SvgCircle({
    required Object cx,
    required Object cy,
    required Object r,
    String? fill,
    String? stroke,
    Object? strokeWidth,
    double? opacity,
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'circle',
          props: mergeComponentProps(
            {
              'cx': cx.toString(),
              'cy': cy.toString(),
              'r': r.toString(),
              if (fill != null) 'fill': fill,
              if (stroke != null) 'stroke': stroke,
              if (strokeWidth != null) 'stroke-width': strokeWidth.toString(),
              if (opacity != null) 'opacity': opacity.toString(),
              ...props,
            },
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
        );
}

/// Inline `<rect>` element for use inside [Svg].
class SvgRect extends FlintElement {
  /// Creates an SVG `<rect>` element.
  SvgRect({
    Object x = 0,
    Object y = 0,
    required Object width,
    required Object height,
    Object? rx,
    Object? ry,
    String? fill,
    String? stroke,
    Object? strokeWidth,
    double? opacity,
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'rect',
          props: mergeComponentProps(
            {
              'x': x.toString(),
              'y': y.toString(),
              'width': width.toString(),
              'height': height.toString(),
              if (rx != null) 'rx': rx.toString(),
              if (ry != null) 'ry': ry.toString(),
              if (fill != null) 'fill': fill,
              if (stroke != null) 'stroke': stroke,
              if (strokeWidth != null) 'stroke-width': strokeWidth.toString(),
              if (opacity != null) 'opacity': opacity.toString(),
              ...props,
            },
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
        );
}

/// Inline `<line>` element for use inside [Svg].
class SvgLine extends FlintElement {
  /// Creates an SVG `<line>` element.
  SvgLine({
    required Object x1,
    required Object y1,
    required Object x2,
    required Object y2,
    String? stroke,
    Object? strokeWidth,
    String? strokeLinecap,
    double? opacity,
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'line',
          props: mergeComponentProps(
            {
              'x1': x1.toString(),
              'y1': y1.toString(),
              'x2': x2.toString(),
              'y2': y2.toString(),
              if (stroke != null) 'stroke': stroke,
              if (strokeWidth != null) 'stroke-width': strokeWidth.toString(),
              if (strokeLinecap != null) 'stroke-linecap': strokeLinecap,
              if (opacity != null) 'opacity': opacity.toString(),
              ...props,
            },
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
        );
}

/// Inline `<g>` group element for use inside [Svg].
class SvgGroup extends FlintElement {
  /// Creates an SVG `<g>` group element.
  SvgGroup({
    String? fill,
    String? stroke,
    Object? strokeWidth,
    String? transform,
    double? opacity,
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
    List<Object?> children = const [],
  }) : super(
          'g',
          props: mergeComponentProps(
            {
              if (fill != null) 'fill': fill,
              if (stroke != null) 'stroke': stroke,
              if (strokeWidth != null) 'stroke-width': strokeWidth.toString(),
              if (transform != null) 'transform': transform,
              if (opacity != null) 'opacity': opacity.toString(),
              ...props,
            },
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
          children: normalizeChildren(null, children),
        );
}

import '../../component_props.dart';
import '../../node.dart';
import '../../style.dart';

/// Semantic `<header>` landmark element.
class Header extends FlintElement {
  /// Creates a `<header>` element with optional child content and styles.
  Header({
    Object? child,
    List<Object?> children = const [],
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'header',
          props: mergeComponentProps(
            props,
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
          children: normalizeChildren(child, children),
        );
}

/// Semantic `<footer>` landmark element.
class Footer extends FlintElement {
  /// Creates a `<footer>` element with optional child content and styles.
  Footer({
    Object? child,
    List<Object?> children = const [],
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'footer',
          props: mergeComponentProps(
            props,
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
          children: normalizeChildren(child, children),
        );
}

/// Semantic `<main>` landmark element.
class Main extends FlintElement {
  /// Creates a `<main>` element with optional child content and styles.
  Main({
    Object? child,
    List<Object?> children = const [],
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'main',
          props: mergeComponentProps(
            props,
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
          children: normalizeChildren(child, children),
        );
}

/// Semantic `<nav>` landmark element.
class Nav extends FlintElement {
  /// Creates a `<nav>` element with optional child content and styles.
  Nav({
    Object? child,
    List<Object?> children = const [],
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'nav',
          props: mergeComponentProps(
            props,
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
          children: normalizeChildren(child, children),
        );
}

/// Semantic `<article>` element.
class Article extends FlintElement {
  /// Creates an `<article>` element with optional child content and styles.
  Article({
    Object? child,
    List<Object?> children = const [],
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'article',
          props: mergeComponentProps(
            props,
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
          children: normalizeChildren(child, children),
        );
}

/// Semantic `<aside>` landmark element.
class Aside extends FlintElement {
  /// Creates an `<aside>` element with optional child content and styles.
  Aside({
    Object? child,
    List<Object?> children = const [],
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
  }) : super(
          'aside',
          props: mergeComponentProps(
            props,
            className: className,
            dartStyle: dartStyle,
            style: style,
          ),
          children: normalizeChildren(child, children),
        );
}

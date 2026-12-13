import '../../component_props.dart';
import '../../node.dart';
import '../../style.dart';

/// Navigation item rendered by [Sidebar].
class SidebarItem {
  /// Visible text shown for the navigation link.
  final String label;

  /// Destination URL for the navigation link.
  final String href;

  /// Optional leading icon or element.
  final Object? icon;

  /// Optional trailing content, such as a count badge.
  final Object? badge;

  /// Whether this item is currently selected.
  final bool active;

  /// Whether this item should render as unavailable.
  final bool disabled;

  /// Additional CSS class for the item link.
  final String? className;

  /// Additional element props for the item link.
  final Map<String, Object?> props;

  /// Additional inline styles for the item link.
  final Map<String, Object?> style;

  /// Additional typed styles for the item link.
  final DartStyle? dartStyle;

  /// Creates a sidebar navigation item.
  const SidebarItem({
    required this.label,
    required this.href,
    this.icon,
    this.badge,
    this.active = false,
    this.disabled = false,
    this.className,
    this.props = const {},
    this.style = const {},
    this.dartStyle,
  });
}

/// A titled group of navigation items, rendered by [Sidebar.groups].
class SidebarGroup {
  /// Group heading; omitted for an untitled group.
  final String? title;

  /// Navigation items inside the group.
  final List<SidebarItem> items;

  /// Creates a titled navigation group.
  const SidebarGroup({this.title, this.items = const []});
}

/// Vertical navigation sidebar with active and collapsed states.
class Sidebar extends FlintElement {
  /// Creates a sidebar from navigation [items].
  Sidebar({
    List<SidebarItem> items = const [],
    List<SidebarGroup> groups = const [],
    String? activePath,
    bool collapsed = false,
    String? className,
    Map<String, Object?> props = const {},
    Map<String, Object?> style = const {},
    DartStyle? dartStyle,
    String? itemClassName,
    String? activeItemClassName,
    Map<String, Object?> itemStyle = const {},
    Map<String, Object?> activeItemStyle = const {},
    Map<String, Object?> groupHeaderStyle = const {},
    DartStyle? itemDartStyle,
    DartStyle? activeItemDartStyle,
    void Function(Object event)? onToggle,
  }) : super(
          'nav',
          props: mergeComponentProps(
            {...props, 'aria-label': props['aria-label'] ?? 'Sidebar'},
            className: className,
            defaultStyle: const {
              'display': 'grid',
              'gap': '6px',
              'padding': '12px',
            },
            dartStyle: dartStyle,
            style: style,
          ),
          children: [
            if (onToggle != null)
              FlintElement(
                'button',
                props: {
                  'type': 'button',
                  'aria-expanded': (!collapsed).toString(),
                  'onClick': onToggle,
                },
                children: normalizeChildren(
                  collapsed ? 'Expand' : 'Collapse',
                  const [],
                ),
              ),
            for (final group in groups) ...[
              if (group.title != null && !collapsed)
                FlintElement(
                  'div',
                  props: {
                    'style': {
                      'padding': '12px 12px 4px',
                      'font-size': '11px',
                      'font-weight': 700,
                      'letter-spacing': '0.04em',
                      'text-transform': 'uppercase',
                      'color': 'var(--color-muted, #667085)',
                      ...groupHeaderStyle,
                    },
                  },
                  children: [FlintText(group.title!)],
                ),
              ..._links(
                group.items,
                activePath: activePath,
                collapsed: collapsed,
                itemClassName: itemClassName,
                activeItemClassName: activeItemClassName,
                itemStyle: itemStyle,
                activeItemStyle: activeItemStyle,
                itemDartStyle: itemDartStyle,
                activeItemDartStyle: activeItemDartStyle,
              ),
            ],
            ..._links(
              items,
              activePath: activePath,
              collapsed: collapsed,
              itemClassName: itemClassName,
              activeItemClassName: activeItemClassName,
              itemStyle: itemStyle,
              activeItemStyle: activeItemStyle,
              itemDartStyle: itemDartStyle,
              activeItemDartStyle: activeItemDartStyle,
            ),
          ],
        );

  static List<FlintElement> _links(
    List<SidebarItem> items, {
    required String? activePath,
    required bool collapsed,
    required String? itemClassName,
    required String? activeItemClassName,
    required Map<String, Object?> itemStyle,
    required Map<String, Object?> activeItemStyle,
    required DartStyle? itemDartStyle,
    required DartStyle? activeItemDartStyle,
  }) {
    return [
      for (final item in items)
        _sidebarLink(
          item,
          active: item.active || item.href == activePath,
          collapsed: collapsed,
          itemClassName: itemClassName,
          activeItemClassName: activeItemClassName,
          itemStyle: itemStyle,
          activeItemStyle: activeItemStyle,
          itemDartStyle: itemDartStyle,
          activeItemDartStyle: activeItemDartStyle,
        ),
    ];
  }

  static FlintElement _sidebarLink(
    SidebarItem item, {
    required bool active,
    required bool collapsed,
    required String? itemClassName,
    required String? activeItemClassName,
    required Map<String, Object?> itemStyle,
    required Map<String, Object?> activeItemStyle,
    required DartStyle? itemDartStyle,
    required DartStyle? activeItemDartStyle,
  }) {
    return FlintElement(
      'a',
      props: mergeComponentProps(
        {
          ...item.props,
          'href': item.disabled ? '#' : item.href,
          if (active) 'aria-current': 'page',
          if (item.disabled) 'aria-disabled': 'true',
        },
        className: joinClassNames([
          itemClassName,
          if (active) activeItemClassName,
          item.className,
        ]),
        defaultStyle: {
          'display': 'flex',
          'align-items': 'center',
          'gap': '10px',
          'min-height': '38px',
          'border-radius': '8px',
          'padding': collapsed ? '0 10px' : '0 12px',
          'text-decoration': 'none',
          'color': active
              ? 'var(--color-primaryText, #1849a9)'
              : 'var(--color-text, #344054)',
          'background':
              active ? 'var(--color-primarySoft, #eff4ff)' : 'transparent',
          'font-weight': active ? 700 : 500,
        },
        variantStyle: active ? activeItemStyle : const {},
        dartStyle:
            active ? activeItemDartStyle ?? itemDartStyle : itemDartStyle,
        style: {...itemStyle, ...item.style},
      ),
      children: [
        if (item.icon != null) toFlintNode(item.icon),
        if (!collapsed)
          FlintElement(
            'span',
            props: const {
              'style': {'flex': '1', 'min-width': '0'},
            },
            children: [FlintText(item.label)],
          ),
        if (!collapsed && item.badge != null) toFlintNode(item.badge),
      ],
    );
  }
}

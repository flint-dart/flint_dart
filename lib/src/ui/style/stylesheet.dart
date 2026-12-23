part of '../style.dart';

/// Responsive breakpoint used by scoped Dart styles.
enum Breakpoint {
  /// Small screens, starting at 640px.
  sm(640),

  /// Medium screens, starting at 768px.
  md(768),

  /// Large screens, starting at 1024px.
  lg(1024),

  /// Extra-large screens, starting at 1280px.
  xl(1280),

  /// 2X-large screens, starting at 1536px.
  xxl(1536);

  /// Minimum viewport width for this breakpoint.
  final int minWidth;

  /// Creates a breakpoint with a minimum width.
  const Breakpoint(this.minWidth);
}

/// Collection of design token values that compile to CSS variables.
class ThemeTokens {
  /// Token values keyed by logical token name.
  final Map<String, Object?> values;

  /// Creates a token collection from [values].
  const ThemeTokens(this.values);

  /// Resolves a token by [name].
  Object? resolve(String name) => values[name];

  /// CSS custom properties generated from token values.
  Map<String, Object?> get cssVariables => {
        for (final entry in values.entries)
          '--${_tokenCssName(entry.key)}': entry.value,
      };
}

/// Built-in Flint UI theme modes.
enum FlintThemeMode {
  /// Light color scheme.
  light('light'),

  /// Dark color scheme.
  dark('dark');

  /// Attribute value used for `data-theme`.
  final String value;

  /// Creates a theme mode.
  const FlintThemeMode(this.value);
}

/// Reference to a design token CSS variable.
class TokenRef {
  /// Logical token name.
  final String name;

  /// Optional fallback value used when the CSS variable is missing.
  final Object? fallback;

  /// Creates a token reference.
  const TokenRef(this.name, {this.fallback});

  /// Converts this reference to a CSS `var(...)` expression.
  String toCss() {
    final variable = 'var(--${_tokenCssName(name)}';
    if (fallback == null) return '$variable)';
    return '$variable, ${cssValue(fallback)})';
  }

  /// Returns the CSS variable reference.
  @override
  String toString() => toCss();
}

/// Creates a reference to a design token.
TokenRef token(String name, {Object? fallback}) {
  return TokenRef(name, fallback: fallback);
}

/// Convenience factories for common theme token namespaces.
class ThemeToken {
  /// Prevents creating a token factory container.
  const ThemeToken._();

  /// References a color token.
  static TokenRef color(String name, {Object? fallback}) =>
      token('color.$name', fallback: fallback);

  /// References a spacing token.
  static TokenRef space(String name, {Object? fallback}) =>
      token('space.$name', fallback: fallback);

  /// References a radius token.
  static TokenRef radius(String name, {Object? fallback}) =>
      token('radius.$name', fallback: fallback);

  /// References a shadow token.
  static TokenRef shadow(String name, {Object? fallback}) =>
      token('shadow.$name', fallback: fallback);

  /// References a font token.
  static TokenRef font(String name, {Object? fallback}) =>
      token('font.$name', fallback: fallback);
}

/// Design theme that groups colors, spacing, radii, shadows, and fonts.
class FlintTheme {
  /// Theme name used for identification.
  final String name;

  /// Color token values keyed by color name.
  final Map<String, Object?> colors;

  /// Spacing token values keyed by spacing name.
  final Map<String, Object?> spacing;

  /// Radius token values keyed by radius name.
  final Map<String, Object?> radii;

  /// Shadow token values keyed by shadow name.
  final Map<String, Object?> shadows;

  /// Font token values keyed by font name.
  final Map<String, Object?> fonts;

  /// Additional token values merged with the named token groups.
  final ThemeTokens tokens;

  /// Creates a Flint UI design theme.
  const FlintTheme({
    this.name = 'flint',
    this.colors = const {},
    this.spacing = const {},
    this.radii = const {},
    this.shadows = const {},
    this.fonts = const {},
    this.tokens = const ThemeTokens({}),
  });

  /// All theme token groups flattened into one token collection.
  ThemeTokens get allTokens {
    final explicitTokens = {
      for (final entry in colors.entries) 'color.${entry.key}': entry.value,
      for (final entry in spacing.entries) 'space.${entry.key}': entry.value,
      for (final entry in radii.entries) 'radius.${entry.key}': entry.value,
      for (final entry in shadows.entries) 'shadow.${entry.key}': entry.value,
      for (final entry in fonts.entries) 'font.${entry.key}': entry.value,
      ...tokens.values,
    };

    final aliases = <String, Object?>{};
    if (colors.containsKey('surface') &&
        !explicitTokens.containsKey('flint-color.surface')) {
      aliases['flint-color.surface'] = colors['surface'];
      aliases['flint-color.panel'] = colors['surface'];
    }
    if (colors.containsKey('surfaceMuted') &&
        !explicitTokens.containsKey('flint-color.surfaceMuted')) {
      aliases['flint-color.surfaceMuted'] = colors['surfaceMuted'];
      aliases['flint-color.panelMuted'] = colors['surfaceMuted'];
    }
    if (colors.containsKey('surfaceBorder') &&
        !explicitTokens.containsKey('flint-color.surfaceBorder')) {
      aliases['flint-color.surfaceBorder'] = colors['surfaceBorder'];
      aliases['flint-color.line'] = colors['surfaceBorder'];
    }
    if (colors.containsKey('text') &&
        !explicitTokens.containsKey('flint-color.text')) {
      aliases['flint-color.text'] = colors['text'];
      aliases['flint-color.ink'] = colors['text'];
    }
    if (colors.containsKey('muted')) {
      if (!explicitTokens.containsKey('color.mutedText')) {
        aliases['color.mutedText'] = colors['muted'];
      }
      if (!explicitTokens.containsKey('color.navText')) {
        aliases['color.navText'] = colors['muted'];
      }
    }
    if (colors.containsKey('text') &&
        !explicitTokens.containsKey('color.docsText')) {
      aliases['color.docsText'] = colors['text'];
    }
    if (colors.containsKey('text') &&
        !explicitTokens.containsKey('color.surfaceInverse')) {
      aliases['color.surfaceInverse'] = colors['text'];
      aliases['color.tooltipBackground'] = colors['text'];
    }
    if (colors.containsKey('surface') &&
        !explicitTokens.containsKey('color.textInverse')) {
      aliases['color.textInverse'] = colors['surface'];
      aliases['color.tooltipText'] = colors['surface'];
    }

    return ThemeTokens({
      ...explicitTokens,
      ...aliases,
    });
  }

  /// CSS custom properties generated from all theme tokens.
  Map<String, Object?> get cssVariables => allTokens.cssVariables;
}

/// Built-in Flint UI themes for quick application defaults.
class FlintThemes {
  /// Prevents creating a theme factory container.
  const FlintThemes._();

  /// Balanced light app theme.
  static const light = FlintTheme(
    name: 'light',
    colors: {
      'page': Color('#f8fafc'),
      'pageText': Color('#0f172a'),
      'surface': Color('#ffffff'),
      'surfaceMuted': Color('#f1f5f9'),
      'surfaceBorder': Color('#e2e8f0'),
      'text': Color('#0f172a'),
      'muted': Color('#64748b'),
      'primarySolid': Color('#2563eb'),
      'primarySoft': Color('#eff6ff'),
      'primaryText': Color('#1d4ed8'),
      'primaryBorder': Color('#bfdbfe'),
      'primaryFocus': Color.rgba(37, 99, 235, 0.28),
      'infoSolid': Color('#0284c7'),
      'infoSoft': Color('#eff8ff'),
      'infoSoftHover': Color('#e0f2fe'),
      'infoText': Color('#0369a1'),
      'infoBorder': Color('#b9e6fe'),
      'infoFocus': Color.rgba(2, 132, 199, 0.28),
      'successSolid': Color('#16a34a'),
      'successSoft': Color('#f0fdf4'),
      'successText': Color('#15803d'),
      'successBorder': Color('#bbf7d0'),
      'successFocus': Color.rgba(22, 163, 74, 0.28),
      'warningSolid': Color('#d97706'),
      'warningSoft': Color('#fffbeb'),
      'warningText': Color('#b45309'),
      'warningBorder': Color('#fde68a'),
      'warningFocus': Color.rgba(217, 119, 6, 0.28),
      'dangerSolid': Color('#dc2626'),
      'dangerSoft': Color('#fef2f2'),
      'dangerText': Color('#b91c1c'),
      'dangerBorder': Color('#fecaca'),
      'dangerFocus': Color.rgba(220, 38, 38, 0.28),
      'inputSurface': Color('#ffffff'),
      'inputBorder': Color('#cbd5e1'),
      'inputText': Color('#0f172a'),
      'disabledText': Color('#94a3b8'),
      'onSolid': Color('#ffffff'),
    },
    spacing: {'cardPadding': SizeValue.rem(1), 'controlY': 10, 'controlX': 14},
    radii: {'sm': 6, 'md': 8, 'lg': 12, 'pill': 9999},
    shadows: {
      'card': Shadow(
        y: 18,
        blur: 48,
        spread: -32,
        color: Color.rgba(15, 23, 42, 0.18),
      ),
    },
    fonts: {'sans': FontFamily.systemSans, 'mono': FontFamily.monospace},
  );

  /// Balanced dark app theme.
  static const dark = FlintTheme(
    name: 'dark',
    colors: {
      'page': Color('#020617'),
      'pageText': Color('#e2e8f0'),
      'surface': Color('#0f172a'),
      'surfaceMuted': Color('#111827'),
      'surfaceBorder': Color.rgba(148, 163, 184, 0.24),
      'text': Color('#f8fafc'),
      'muted': Color('#94a3b8'),
      'primarySolid': Color('#60a5fa'),
      'primarySoft': Color.rgba(37, 99, 235, 0.16),
      'primaryText': Color('#bfdbfe'),
      'primaryBorder': Color.rgba(96, 165, 250, 0.38),
      'primaryFocus': Color.rgba(96, 165, 250, 0.34),
      'infoSolid': Color('#38bdf8'),
      'infoSoft': Color.rgba(14, 165, 233, 0.16),
      'infoSoftHover': Color.rgba(14, 165, 233, 0.24),
      'infoText': Color('#bae6fd'),
      'infoBorder': Color.rgba(56, 189, 248, 0.38),
      'infoFocus': Color.rgba(56, 189, 248, 0.34),
      'successSolid': Color('#4ade80'),
      'successSoft': Color.rgba(34, 197, 94, 0.16),
      'successText': Color('#bbf7d0'),
      'successBorder': Color.rgba(74, 222, 128, 0.38),
      'successFocus': Color.rgba(74, 222, 128, 0.34),
      'warningSolid': Color('#fbbf24'),
      'warningSoft': Color.rgba(245, 158, 11, 0.16),
      'warningText': Color('#fde68a'),
      'warningBorder': Color.rgba(251, 191, 36, 0.38),
      'warningFocus': Color.rgba(251, 191, 36, 0.34),
      'dangerSolid': Color('#f87171'),
      'dangerSoft': Color.rgba(239, 68, 68, 0.16),
      'dangerText': Color('#fecaca'),
      'dangerBorder': Color.rgba(248, 113, 113, 0.38),
      'dangerFocus': Color.rgba(248, 113, 113, 0.34),
      'inputSurface': Color('#020617'),
      'inputBorder': Color.rgba(148, 163, 184, 0.34),
      'inputText': Color('#f8fafc'),
      'disabledText': Color('#64748b'),
      'onSolid': Color('#020617'),
    },
    spacing: {'cardPadding': SizeValue.rem(1), 'controlY': 10, 'controlX': 14},
    radii: {'sm': 6, 'md': 8, 'lg': 12, 'pill': 9999},
    shadows: {
      'card': Shadow(
        y: 18,
        blur: 48,
        spread: -32,
        color: Color.rgba(0, 0, 0, 0.44),
      ),
    },
    fonts: {'sans': FontFamily.systemSans, 'mono': FontFamily.monospace},
  );
}

/// Light and dark theme pair used by [RootDesign].
class FlintThemeProvider {
  /// Light theme tokens.
  final FlintTheme light;

  /// Dark theme tokens.
  final FlintTheme dark;

  /// Theme mode used for the base `:root` tokens.
  final FlintThemeMode initialMode;

  /// Creates a provider from explicit light and dark themes.
  const FlintThemeProvider({
    this.light = FlintThemes.light,
    this.dark = FlintThemes.dark,
    this.initialMode = FlintThemeMode.light,
  });

  /// Theme selected by [initialMode].
  FlintTheme get initialTheme {
    return initialMode == FlintThemeMode.dark ? dark : light;
  }
}

/// CSS rule with base styles and common interaction state styles.
class StyleRule {
  /// Base CSS declarations.
  final Map<String, Object?> styles;

  /// CSS declarations for `:hover`.
  final Map<String, Object?> hover;

  /// CSS declarations for `:focus`.
  final Map<String, Object?> focus;

  /// CSS declarations for `:focus-visible`.
  final Map<String, Object?> focusVisible;

  /// CSS declarations for `:active`.
  final Map<String, Object?> active;

  /// CSS declarations for `:disabled`.
  final Map<String, Object?> disabled;

  /// CSS declarations for `:checked`.
  final Map<String, Object?> checked;

  /// CSS declarations for `[aria-selected="true"]`.
  final Map<String, Object?> selected;

  /// CSS declarations for `[aria-expanded="true"]`.
  final Map<String, Object?> expanded;

  /// CSS declarations for `[aria-invalid="true"]`.
  final Map<String, Object?> invalid;

  /// Nested rules used inside at-rules such as media queries.
  final Map<String, Map<String, Object?>> nestedRules;

  /// Creates a style rule with optional interaction state declarations.
  const StyleRule(
    this.styles, {
    this.hover = const {},
    this.focus = const {},
    this.focusVisible = const {},
    this.active = const {},
    this.disabled = const {},
    this.checked = const {},
    this.selected = const {},
    this.expanded = const {},
    this.invalid = const {},
  }) : nestedRules = const {};

  /// Creates a nested style rule for an at-rule.
  const StyleRule.nested(this.nestedRules)
      : styles = const {},
        hover = const {},
        focus = const {},
        focusVisible = const {},
        active = const {},
        disabled = const {},
        checked = const {},
        selected = const {},
        expanded = const {},
        invalid = const {};
}

// Expando cache for StyleSheet.cssText — allows memoization while keeping the
// const constructor intact. Each StyleSheet instance is computed at most once.
final _stylesheetCssTextCache = Expando<String>();

/// Named stylesheet that compiles class-based style rules to CSS text.
class StyleSheet {
  /// Stylesheet namespace used in generated class names.
  final String name;

  /// Style rules keyed by selector or class key.
  final Map<String, StyleRule> rules;

  /// Optional tokens used to resolve [TokenRef] values.
  final ThemeTokens? tokens;

  /// Creates a named stylesheet from [rules].
  const StyleSheet(this.name, this.rules, {this.tokens});

  /// Returns the generated class name for [key].
  String className(String key) {
    final normalized = key.startsWith('.') ? key.substring(1) : key;
    return '${_safeCssIdent(name)}-${_safeCssIdent(normalized)}';
  }

  /// Compiled CSS text for this stylesheet.
  /// The result is memoized per instance — computed at most once.
  String get cssText => _stylesheetCssTextCache[this] ??= _compileCssText();

  String _compileCssText() {
    final chunks = <String>[];

    for (final entry in rules.entries) {
      final selector = entry.key;
      final rule = entry.value;

      if (selector.startsWith('@')) {
        final nested = rule.nestedRules.entries.map((nestedEntry) {
          return _compileRule(
            _selector(nestedEntry.key),
            nestedEntry.value,
          );
        }).join('\n');
        chunks.add('$selector {\n$nested\n}');
        continue;
      }

      final classSelector = _selector(selector);
      chunks.add(_compileRule(classSelector, rule.styles));
      _appendState(chunks, classSelector, ':hover', rule.hover);
      _appendState(chunks, classSelector, ':focus', rule.focus);
      _appendState(chunks, classSelector, ':focus-visible', rule.focusVisible);
      _appendState(chunks, classSelector, ':active', rule.active);
      _appendState(chunks, classSelector, ':disabled', rule.disabled);
      _appendState(chunks, classSelector, ':checked', rule.checked);
      _appendState(
        chunks,
        classSelector,
        '[aria-selected="true"]',
        rule.selected,
      );
      _appendState(
        chunks,
        classSelector,
        '[aria-expanded="true"]',
        rule.expanded,
      );
      _appendState(
        chunks,
        classSelector,
        '[aria-invalid="true"]',
        rule.invalid,
      );
    }

    return chunks.where((chunk) => chunk.trim().isNotEmpty).join('\n');
  }

  String _selector(String selector) {
    if (selector.startsWith('.')) return '.${className(selector)}';
    return selector;
  }

  String _compileRule(String selector, Map<String, Object?> styles) {
    final body = _styleBody(styles);
    final scrollbar = _scrollbarRule(selector, styles['scrollbar-display']);
    if (body.isEmpty) return scrollbar;
    return [
      '$selector {\n$body\n}',
      if (scrollbar.isNotEmpty) scrollbar,
    ].join('\n');
  }

  void _appendState(
    List<String> chunks,
    String selector,
    String state,
    Map<String, Object?> styles,
  ) {
    final rule = _compileRule('$selector$state', styles);
    if (rule.isNotEmpty) chunks.add(rule);
  }

  String _styleBody(Map<String, Object?> styles) {
    final entries = styles.entries
        .where((entry) => entry.value != null)
        .where((entry) => entry.key != 'scrollbar-display')
        .map((entry) => '  ${entry.key}: ${_resolveValue(entry.value)};')
        .toList(growable: false);
    return entries.join('\n');
  }

  String _resolveValue(Object? value) {
    if (value is TokenRef) {
      return cssValue(tokens?.resolve(value.name) ?? '');
    }
    if (value is Iterable) {
      return value.map(_resolveValue).join(' ');
    }
    return cssValue(value);
  }
}

/// One step in a CSS `@keyframes` animation.
class KeyframeStep {
  /// Step offset such as `from`, `to`, or a percentage.
  final Object offset;

  /// Style declarations for this keyframe step.
  final DartStyle style;

  /// Creates a keyframe step at [offset].
  const KeyframeStep(this.offset, this.style);

  /// Creates a `from` keyframe step.
  const KeyframeStep.from(this.style) : offset = 'from';

  /// Creates a `to` keyframe step.
  const KeyframeStep.to(this.style) : offset = 'to';

  /// Creates a percentage keyframe step.
  const KeyframeStep.percent(num percent, this.style) : offset = percent;

  /// CSS selector for this keyframe step.
  String get selector {
    if (offset is num) return '$offset%';
    return offset.toString();
  }
}

/// CSS `@keyframes` animation built from typed style steps.
class StyleKeyframes {
  /// Animation name.
  final String name;

  /// Ordered keyframe steps.
  final List<KeyframeStep> steps;

  /// Creates keyframes from a [name] and [steps].
  const StyleKeyframes(this.name, this.steps);

  /// Creates keyframes with `from` and `to` steps.
  factory StyleKeyframes.fromTo({
    required String name,
    required DartStyle from,
    required DartStyle to,
  }) {
    return StyleKeyframes(name, [KeyframeStep.from(from), KeyframeStep.to(to)]);
  }

  /// Creates a reusable rotate animation.
  static StyleKeyframes spin({String name = 'flint-spin'}) {
    return StyleKeyframes.fromTo(
      name: name,
      from: DartStyle(transform: StyleTransform.rotate(0)),
      to: DartStyle(transform: StyleTransform.rotate('360deg')),
    );
  }

  /// Creates a reusable fade-in animation.
  static StyleKeyframes fadeIn({String name = 'flint-fade-in'}) {
    return StyleKeyframes.fromTo(
      name: name,
      from: const DartStyle(opacity: 0),
      to: const DartStyle(opacity: 1),
    );
  }

  /// Creates a reusable slide-up animation.
  static StyleKeyframes slideUp({String name = 'flint-slide-up'}) {
    return StyleKeyframes.fromTo(
      name: name,
      from: const DartStyle(opacity: 0, transform: 'translateY(16px)'),
      to: const DartStyle(opacity: 1, transform: 'translateY(0)'),
    );
  }

  /// Creates a reusable slide-down animation.
  static StyleKeyframes slideDown({String name = 'flint-slide-down'}) {
    return StyleKeyframes.fromTo(
      name: name,
      from: const DartStyle(opacity: 0, transform: 'translateY(-16px)'),
      to: const DartStyle(opacity: 1, transform: 'translateY(0)'),
    );
  }

  /// Creates a reusable scale-in animation.
  static StyleKeyframes scaleIn({String name = 'flint-scale-in'}) {
    return StyleKeyframes.fromTo(
      name: name,
      from: const DartStyle(opacity: 0, transform: 'scale(0.95)'),
      to: const DartStyle(opacity: 1, transform: 'scale(1)'),
    );
  }

  /// Builds a CSS `animation` shorthand string referencing [name].
  String animation({
    Duration duration = const Duration(milliseconds: 300),
    String timingFunction = 'ease',
    Duration? delay,
    Object? iterationCount,
    String? direction,
    String? fillMode,
  }) {
    final parts = <String>[
      name,
      '${duration.inMilliseconds}ms',
      timingFunction,
      if (delay != null) '${delay.inMilliseconds}ms',
      if (iterationCount != null) iterationCount.toString(),
      if (direction != null) direction,
      if (fillMode != null) fillMode,
    ];
    return parts.join(' ');
  }

  /// Compiled CSS `@keyframes` text.
  String get cssText {
    final body = steps
        .map((step) {
          final stepBody = rootStyleToCss(step.style.toMap());
          if (stepBody.isEmpty) return '';
          return '  ${step.selector} { $stepBody; }';
        })
        .where((chunk) => chunk.isNotEmpty)
        .join('\n');
    if (body.isEmpty) return '';
    return '@keyframes $name {\n$body\n}';
  }
}

/// Global design CSS for root, document, and app-wide selectors.
class RootDesign {
  /// Unique name used when registering this root design.
  final String name;

  /// Optional theme whose tokens are emitted as CSS variables.
  final FlintTheme? theme;

  /// Optional built-in light/dark theme provider.
  final FlintThemeProvider? themeProvider;

  /// Styles emitted for the `:root` selector.
  final DartStyle? root;

  /// Styles emitted for the `html` selector.
  final DartStyle? html;

  /// Styles emitted for the `body` selector.
  final DartStyle? body;

  /// Styles emitted for the universal `*` selector.
  final DartStyle? all;

  /// Styles emitted for the `a` selector.
  final DartStyle? links;

  /// Additional global selectors and their styles.
  final Map<String, DartStyle> selectors;

  /// Global keyframes emitted with the root design.
  final List<StyleKeyframes> keyframes;

  /// Creates a global root design.
  const RootDesign({
    this.name = 'root',
    this.theme,
    this.themeProvider,
    this.root,
    this.html,
    this.body,
    this.all,
    this.links,
    this.selectors = const {},
    this.keyframes = const [],
  });

  /// Compiled global CSS text.
  String get cssText {
    final activeTheme = theme ?? themeProvider?.initialTheme;
    final chunks = <String>[
      if (activeTheme != null)
        _compileRootMap(':root', activeTheme.cssVariables),
      if (themeProvider != null)
        _compileRootMap(
          ':root[data-theme="light"], [data-theme="light"]',
          themeProvider!.light.cssVariables,
        ),
      if (themeProvider != null)
        _compileRootMap(
          ':root[data-theme="dark"], [data-theme="dark"]',
          themeProvider!.dark.cssVariables,
        ),
      if (root != null) _compileRootRule(':root', root!),
      if (all != null) _compileRootRule('*', all!),
      if (html != null) _compileRootRule('html', html!),
      if (body != null) _compileRootRule('body', body!),
      if (links != null) _compileRootRule('a', links!),
      for (final entry in selectors.entries)
        _compileRootRule(entry.key, entry.value),
      for (final keyframe in keyframes) keyframe.cssText,
    ];

    return chunks.where((chunk) => chunk.trim().isNotEmpty).join('\n');
  }

  String _compileRootRule(String selector, DartStyle style) {
    final styleMap = style.toMap();
    final body = _rootStyleToCss(styleMap);
    final scrollbar = _scrollbarRule(selector, styleMap['scrollbar-display']);
    if (body.trim().isEmpty) return scrollbar;
    return [
      '$selector { $body; }',
      if (scrollbar.isNotEmpty) scrollbar,
    ].join('\n');
  }

  String _compileRootMap(String selector, Map<String, Object?> style) {
    final body = _rootStyleToCss(style);
    if (body.trim().isEmpty) return '';
    return '$selector { $body; }';
  }

  String _rootStyleToCss(Map<String, Object?> style) {
    return rootStyleToCss(style);
  }
}

/// Converts a style map into root-level CSS declarations.
String rootStyleToCss(Map<String, Object?> style) {
  return style.entries
      .where(
        (entry) =>
            entry.value != null &&
            entry.key != '_cssText' &&
            entry.key != 'scrollbar-display',
      )
      .map((entry) => '${entry.key}: ${_rootCssValue(entry.key, entry.value)}')
      .join('; ');
}

String _scrollbarRule(String selector, Object? value) {
  if (value?.toString().trim().toLowerCase() != 'none') return '';
  return [
    '$selector::-webkit-scrollbar { width: 0; height: 0; display: none; }',
    '$selector::-webkit-scrollbar-track { background: transparent; }',
    '$selector::-webkit-scrollbar-thumb { background: transparent; }',
  ].join('\n');
}

String _rootCssValue(String property, Object? value) {
  const unitlessProperties = {
    'flex',
    'flex-grow',
    'flex-shrink',
    'font-weight',
    'line-height',
    'opacity',
    'z-index',
  };

  return cssValue(value, unitlessNumber: unitlessProperties.contains(property));
}

String _tokenCssName(String name) => _safeCssIdent(name.replaceAll('.', '-'));

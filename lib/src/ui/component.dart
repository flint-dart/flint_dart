import 'node.dart';

/// Callback used to mutate component state before a rerender is scheduled.
typedef FlintStateUpdater = void Function();

/// Backwards-compatible alias for [StatefulComponent].
///
/// Prefer extending [StatefulComponent] or [StatelessComponent] in new code so
/// state preservation is explicit at the class declaration.
typedef Component = StatefulComponent;

/// Return type for component build methods.
///
/// A view can be a node, another component, text, or an iterable of renderable
/// values. Flint normalizes it before rendering.
typedef View = Object?;

/// Base class for reusable Flint UI components.
///
/// Prefer extending [StatelessComponent] for presentation widgets, or
/// [StatefulComponent] for components that manage local state or lifecycle.
/// Extending [StatelessComponent] or [StatefulComponent] directly makes state
/// preservation explicit and helps developer tools (and AI assistants) reason
/// about the component structure.
abstract class FlintComponent extends FlintNode {
  /// Creates a reusable Flint UI component with an optional identity [key].
  FlintComponent({Object? key}) : _key = key;

  final Object? _key;

  /// Optional identity key used by the reconciler to preserve this component's
  /// state across sibling reorders, insertions, and removals — or to reset
  /// state when the key changes.
  Object? get key => _key;

  void Function()? _scheduleRender;
  bool _initialized = false;

  /// Whether [ensureInitialized] ([initProps] and [initState]) has run on this
  /// component instance.
  bool get isInitialized => _initialized;

  /// Whether this component is currently running in a browser JS runtime.
  bool get isBrowser => const bool.fromEnvironment('dart.library.js_interop');

  /// Whether this component is currently running on the server (SSR / VM).
  bool get isServer => !isBrowser;

  /// Builds this component's renderable output.
  ///
  /// App code can return a node, another component, text, or an iterable of
  /// renderable values. The renderer normalizes the value internally.
  View build();

  /// Whether Flint should preserve this component instance across parent
  /// rerenders when the runtime type and tree position match.
  ///
  /// Components are replaced by default when their parent rebuilds so
  /// constructor values always stay fresh. A component still keeps its local
  /// fields when it calls [setState] itself, because that rerenders the same
  /// mounted instance directly.
  ///
  /// Override this to `true` for custom [FlintComponent] subclasses that must
  /// survive parent rerenders. [StatefulComponent] instances that keep state on
  /// the component are preserved automatically.
  bool get preserveState => false;

  /// Applies [update] and schedules this component to render again.
  ///
  /// Pass `render: false` when the state change is intentionally internal and
  /// should not repaint the DOM, such as mirroring raw input text that is
  /// already visible in the focused control.
  void setState(FlintStateUpdater update, {bool render = true}) {
    update();
    if (!render) return;
    _scheduleRender?.call();
  }

  /// Universal synchronous hook called before [initState] and [build] on BOTH
  /// the server (SSR) and the browser client.
  ///
  /// Also called after [updateFrom] when a preserved component receives new
  /// props from its parent.
  void initProps() {}

  /// Universal synchronous lifecycle hook called once before the first [build]
  /// on BOTH the server (SSR) and the browser client.
  ///
  /// Use this to initialize `late` fields or derive initial state from `props`
  /// so SSR (`res.page`) never encounters a `LateInitializationError`.
  /// Keep browser-only DOM queries and network calls in [didMount].
  void initState() {}

  /// Ensures [initProps] and [initState] have executed once before [build].
  void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    initProps();
    initState();
  }

  /// Called after the component is first mounted in the browser DOM.
  ///
  /// Note: This is browser-only and does NOT run during server-side rendering
  /// (SSR). Initialize `late` fields used by [build] in the constructor,
  /// [initProps], or [initState] instead.
  void didMount() {}

  /// Called after the component updates following a rerender.
  void didUpdate() {}

  /// Legacy hook for copying constructor values during instance preservation.
  ///
  /// New stateful components should use [StatefulComponent.createState] so
  /// Flint can retain local state while rebuilding with fresh component inputs.
  @Deprecated(
    'Use createState() and State<T> instead. This hook will be removed in 1.7.0.',
  )
  void updateFrom(covariant FlintComponent next) {}

  /// Whether this component should rerender when it is updated from a new
  /// instance in the parent tree.
  ///
  /// Defaults to `true`. Override this to return `false` to prevent the component
  /// from clearing and rebuilding its DOM nodes during parent rerenders.
  bool shouldUpdate(covariant FlintComponent next) => true;

  /// Called before the component is removed from the tree.
  void willUnmount() {}

  /// Attaches the render scheduler used by [setState].
  void attach(void Function() scheduleRender) {
    _scheduleRender = scheduleRender;
  }
}

/// Base contract for strongly-typed page and component props that can be
/// serialized across the server-to-UI boundary.
abstract interface class FlintProps {
  /// Converts this typed props object into a JSON-encodable map.
  Map<String, dynamic> toJson();
}

/// Base class for components that own local state or lifecycle resources.
///
/// Supports optional strongly-typed [TProps] by default (`StatefulComponent<MyProps>`),
/// while remaining usable without type arguments (`StatefulComponent`).
///
/// Existing components may keep mutable fields directly on this object;
/// StatefulComponent instances are preserved automatically across parent
/// rebuilds. New components should keep mutable fields in a [State] object from
/// [createState], especially when they also receive constructor values that can
/// change during a parent rebuild. Flint retains the [State] and attaches it to
/// the fresh component so `widget.*` reflects the latest constructor values.
abstract class StatefulComponent<TProps> extends FlintComponent {
  /// Creates a stateful component with optional strongly-typed [props] and
  /// identity [key].
  StatefulComponent([TProps? props, Object? key])
      : _props = props,
        super(key: key);

  TProps? _props;
  State? _state;
  bool _stateResolved = false;

  /// Strongly-typed props passed to this component.
  TProps get props => _props as TProps;
  set props(covariant TProps value) => _props = value;

  /// Optionally creates a separate mutable [State] object for this component.
  State? createState() => null;

  State? get _attachedState {
    if (!_stateResolved) {
      _stateResolved = true;
      final created = createState();
      if (created != null) {
        created._widget = this;
        _state = created;
      }
    }
    return _state;
  }

  /// Whether this component delegates its mutable state to a [State] object.
  bool get hasExternalState => _attachedState != null;

  /// The attached [State] object when [createState] is overridden.
  State? get state => _attachedState;

  /// Transfers the existing [State] from [previous] to this component instance
  /// during reconciliation and points [State.widget] at `this`.
  void adoptStateFrom(StatefulComponent previous) {
    final existing = previous._state;
    if (existing != null) {
      _state = existing;
      _stateResolved = true;
      existing._widget = this;
    }
  }

  /// Notifies the attached [State] that its component configuration changed.
  void notifyDidUpdateWidget(StatefulComponent oldWidget) {
    _state?.didUpdateWidget(oldWidget);
  }

  /// Preserve the component instance by default for compatibility with
  /// stateful components that keep mutable fields on the component itself.
  /// Components using an external [State] still adopt that state into the fresh
  /// component instance during parent reconciliation.
  @override
  bool get preserveState => true;

  @override
  void attach(void Function() scheduleRender) {
    super.attach(scheduleRender);
    _attachedState?._attach(scheduleRender);
  }

  @override
  void ensureInitialized() {
    final s = _attachedState;
    if (s != null) {
      if (s._initialized) return;
      s._initialized = true;
      s.initState();
      return;
    }
    super.ensureInitialized();
  }

  @override
  View build() {
    final s = _attachedState;
    if (s != null) return s.build();
    throw UnimplementedError(
      '$runtimeType must override either build() or createState().',
    );
  }

  @override
  void didMount() {
    _attachedState?.didMount();
  }

  @override
  void didUpdate() {
    _attachedState?.didUpdate();
  }

  @override
  void willUnmount() {
    final s = _state;
    if (s != null) {
      s._mounted = false;
      s.willUnmount();
      s.dispose();
    }
  }

  @override
  @Deprecated(
    'Use createState() and State<T> instead. This hook will be removed in 1.7.0.',
  )
  void updateFrom(covariant StatefulComponent<TProps> next) {
    _props = next._props;
  }
}

/// Backwards-compatible alias for [StatefulComponent] with explicit [TProps].
typedef TypedStatefulComponent<TProps> = StatefulComponent<TProps>;

/// Base class for components that only render constructor-provided values.
///
/// Supports optional strongly-typed [TProps] by default (`StatelessComponent<MyProps>`),
/// while remaining usable without type arguments (`StatelessComponent`).
abstract class StatelessComponent<TProps> extends FlintComponent {
  /// Creates a stateless component with optional strongly-typed [props] and
  /// identity [key].
  StatelessComponent([TProps? props, Object? key])
      : _props = props,
        super(key: key);

  final TProps? _props;

  /// Strongly-typed props passed to this component.
  TProps get props => _props as TProps;
}

/// Backwards-compatible alias for [StatelessComponent] with explicit [TProps].
typedef TypedStatelessComponent<TProps> = StatelessComponent<TProps>;

/// Component wrapper for a function that returns renderable output.
class FunctionalComponent extends StatelessComponent {
  /// Builds the node tree for this functional component.
  final View Function() builder;

  /// Creates a component backed by [builder].
  FunctionalComponent(this.builder);

  /// Builds this component by calling [builder].
  @override
  View build() => builder();
}

/// Mutable state object for a [StatefulComponent] that overrides `createState()`.
///
/// Preserved across parent rebuilds while [widget] (and [component]) is
/// automatically updated to the newest [T] instance before [didUpdateWidget]
/// and [build].
abstract class State<T extends StatefulComponent> {
  StatefulComponent? _widget;
  void Function()? _scheduleRender;
  bool _initialized = false;
  bool _mounted = true;

  /// The current configuration component for this state object.
  T get widget => _widget as T;

  /// Alias for [widget] matching Flint's component terminology.
  T get component => _widget as T;

  /// Whether this state object is currently mounted in the tree.
  bool get mounted => _mounted;

  /// Whether this state is running in a browser JS runtime.
  bool get isBrowser => const bool.fromEnvironment('dart.library.js_interop');

  /// Whether this state is running on the server (SSR / VM).
  bool get isServer => !isBrowser;

  void _attach(void Function() scheduleRender) {
    _scheduleRender = scheduleRender;
    _mounted = true;
  }

  /// Applies [update] and schedules a rerender of this widget's subtree.
  void setState(FlintStateUpdater update, {bool render = true}) {
    update();
    if (!render || !_mounted) return;
    _scheduleRender?.call();
  }

  /// Universal synchronous hook called once before the first [build] on both
  /// server (SSR) and browser client.
  void initState() {}

  /// Called after the widget is first mounted in the browser DOM.
  void didMount() {}

  /// Called before [build] whenever the parent rebuilds this widget with a new
  /// instance of the same runtime type.
  void didUpdateWidget(covariant T oldWidget) {}

  /// Called after the widget finishes updating in the browser DOM.
  void didUpdate() {}

  /// Called before the widget is removed from the tree.
  void willUnmount() {}

  /// Called when this state object is permanently removed from the tree.
  void dispose() {}

  /// Builds this widget's renderable output using [widget] and local state.
  View build();
}

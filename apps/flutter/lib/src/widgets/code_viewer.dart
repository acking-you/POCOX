import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:pocox/l10n/gen/app_localizations.dart';
import 'package:pocox/src/app_icons.dart';
import 'package:pocox/src/code_highlight.dart';
import 'package:pocox/src/desktop_theme.dart';
import 'package:pocox/src/fonts.dart';
import 'package:pocox/src/theme.dart';
import 'package:pocox/src/widgets/app_toast.dart';
import 'package:pocox/src/widgets/image_viewer_motion.dart';
import 'package:pocox/src/widgets/window_title_bar.dart';

part 'code_viewer_chrome.dart';
part 'code_viewer_lines.dart';
part 'code_viewer_scroll.dart';

/// Fullscreen code viewer: a block of code, a step's output or a file, on a
/// page of its own.
///
/// Lines are numbered in a gutter that stays put while the code scrolls
/// sideways, and can be wrapped instead. The text size follows a pinch (or
/// the wheel with Ctrl or ⌘, the trackpad, and keys on desktop), giving like
/// a rubber band past its limits; a readout says the size while it changes.
/// Pulled down past its top, the page lifts away like a card and, let go far
/// or fast enough, closes; otherwise it springs back. Long sources are laid
/// out a line at a time, highlighted from one parse.
class CodeViewerPage extends StatefulWidget {
  /// Shows [code] highlighted as [language] under [title].
  const CodeViewerPage({
    super.key,
    required this.code,
    this.language = '',
    this.title,
  });

  /// The source, shown as-is.
  final String code;

  /// Grammar to highlight with (a fence info string or a file extension);
  /// unknown or empty renders plain.
  final String language;

  /// Bar title: a block's label or a file name; defaults to [language], or
  /// "text".
  final String? title;

  /// Pushes the viewer over the current route.
  static Future<void> show(
    BuildContext context, {
    required String code,
    String language = '',
    String? title,
  }) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Navigator.of(context).push(
      PageRouteBuilder<void>(
        // The transcript shows behind a page pulled down to close.
        opaque: false,
        transitionDuration: still
            ? Duration.zero
            : const Duration(milliseconds: 260),
        reverseTransitionDuration: still
            ? Duration.zero
            : const Duration(milliseconds: 220),
        pageBuilder: (_, _, _) =>
            CodeViewerPage(code: code, language: language, title: title),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(0, 0.04),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  State<CodeViewerPage> createState() => _CodeViewerPageState();
}

/// A point of the code, in units of the text size, that a zoom keeps under
/// the fingers.
typedef _Anchor = ({double x, double y});

class _CodeViewerPageState extends State<CodeViewerPage>
    with TickerProviderStateMixin {
  /// The text size at 100%, before the system's text scaling.
  static const double _defaultSize = 13.5;
  static const double _minSize = 8;
  static const double _maxSize = 32;

  /// Size steps the buttons and keys walk through.
  static const double _sizeStep = 1.15;

  /// Line height, in units of the text size.
  static const double _lineHeight = 1.5;

  /// Distance, or downward speed, at which a page pulled down closes when
  /// let go.
  static const double _closeDistance = 120;
  static const double _closeVelocity = 800;

  static const double _padTop = 10;
  static const double _padEnd = 24;
  static const double _gutterGap = 16;

  static final SpringDescription _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 420,
    ratio: 0.86,
  );

  late final _Lines _lines = _Lines(widget.code);
  late final HighlightRuns _runs = HighlightRuns(() {
    if (mounted) setState(() {});
  });

  /// 100%: the default size under the system's text scaling.
  double _baseSize = _defaultSize;
  double _size = _defaultSize;
  bool _sized = false;
  bool _wrap = false;

  late final _vertical = _ViewerScrollController(this, pulls: true);
  late final _horizontal = _ViewerScrollController(this, pulls: false);

  /// How far the page is pulled down.
  final _lift = ValueNotifier<double>(0);
  late final AnimationController _liftMotion;

  /// Whether a drag is pulling the page, so its end decides.
  bool _pulling = false;
  bool _closing = false;

  /// Fingers on the code, where they are.
  final Map<int, Offset> _pointers = {};

  /// Whether this touch is a zoom: from a second finger, or a trackpad
  /// pinch, until every finger lifts. Scrolling waits meanwhile.
  bool _zooming = false;
  ({double span, double size, _Anchor anchor})? _pinch;
  ({double size, _Anchor anchor})? _trackpad;
  Offset _focal = Offset.zero;

  late final AnimationController _sizeMotion;
  double _sizeFrom = _defaultSize;
  double _sizeTo = _defaultSize;
  _Anchor _sizeAnchor = (x: 0, y: 0);
  Offset _sizeFocal = Offset.zero;

  /// Whether the size readout shows, while the size changes and a moment
  /// after.
  final _readout = ValueNotifier<bool>(false);
  Timer? _readoutTimer;

  /// The code's area, as of the last layout.
  Size _viewport = Size.zero;
  double _padBottom = 0;

  /// Widths measured at [_defaultSize]; monospace widths scale with size.
  double? _codeWidthRef;
  double? _digitsWidthRef;

  bool get _numbered => _lines.length > 1;

  /// Pulling down to close is a touch gesture; desktop closes with a
  /// button or Escape.
  bool get _canPull => !isDesktop;

  @override
  void initState() {
    super.initState();
    _runs.load(widget.code, widget.language);
    _liftMotion = AnimationController.unbounded(vsync: this)
      ..addListener(() => _lift.value = math.max(0, _liftMotion.value));
    _sizeMotion =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          final t = Curves.easeOutCubic.transform(_sizeMotion.value);
          _applySize(
            _sizeFrom + (_sizeTo - _sizeFrom) * t,
            _sizeAnchor,
            _sizeFocal,
          );
        });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_sized) return;
    // The system's text scaling picks where the size starts; from there the
    // viewer sizes its text itself.
    _sized = true;
    _baseSize = MediaQuery.textScalerOf(context).scale(_defaultSize);
    _size = _sizeTo = _baseSize;
  }

  @override
  void dispose() {
    _readoutTimer?.cancel();
    _runs.dispose();
    _liftMotion.dispose();
    _sizeMotion.dispose();
    _vertical.dispose();
    _horizontal.dispose();
    _lift.dispose();
    _readout.dispose();
    super.dispose();
  }

  double get _maxSizeHere => math.max(_maxSize, _baseSize * 2);

  Duration _duration(int milliseconds) =>
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
      ? Duration.zero
      : Duration(milliseconds: milliseconds);

  TextStyle _mono(double size, Color color) => TextStyle(
    fontFamily: monoFontFamily,
    fontFamilyFallback: monoCjkFallback,
    fontSize: size,
    height: _lineHeight,
    leadingDistribution: TextLeadingDistribution.even,
    color: color,
  );

  /// One line height for every line, whatever glyph a fallback font draws,
  /// so the gutter and a fixed row extent line up.
  StrutStyle _strut(double size) => StrutStyle(
    fontFamily: monoFontFamily,
    fontFamilyFallback: monoCjkFallback,
    fontSize: size,
    height: _lineHeight,
    leadingDistribution: TextLeadingDistribution.even,
    forceStrutHeight: true,
  );

  void _measure() {
    if (_codeWidthRef != null) return;
    final style = _mono(_defaultSize, const Color(0xff000000));
    double width(String text) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    var widest = 0.0;
    for (final line in _lines.widest) {
      widest = math.max(
        widest,
        width(widget.code.substring(_lines.starts[line], _lines.ends[line])),
      );
    }
    _codeWidthRef = widest;
    _digitsWidthRef = width('0' * math.max(2, '${_lines.length}'.length));
  }

  double _gutterAt(double size) => _numbered
      ? _gutterGap + _digitsWidthRef! * size / _defaultSize + _gutterGap
      : _gutterGap;

  /// The unwrapped code's width at [size], with a character's slack for a
  /// line wider than its estimate.
  double _contentWidthAt(double size) =>
      _gutterAt(size) + _codeWidthRef! * size / _defaultSize + size + _padEnd;

  double _maxVerticalAt(double size) {
    if (_wrap) {
      // Wrapped lines have no known height until laid out: scale the
      // current extent, and settle once the zoom ends.
      if (!_vertical.hasClients) return 0;
      final height =
          (_vertical.position.maxScrollExtent + _viewport.height) *
          size /
          _size;
      return math.max(0, height - _viewport.height);
    }
    final height = _padTop + _lines.length * size * _lineHeight + _padBottom;
    return math.max(0, height - _viewport.height);
  }

  double _maxHorizontalAt(double size) =>
      math.max(0, _contentWidthAt(size) - _viewport.width);

  _Anchor _anchorAt(Offset focal) {
    final top = _vertical.hasClients ? _vertical.offset : 0.0;
    final left = _horizontal.hasClients ? _horizontal.offset : 0.0;
    return (
      x: math.max(0, left + focal.dx - _gutterAt(_size)) / _size,
      y: (top + focal.dy - _padTop) / _size,
    );
  }

  /// Sets the text size, keeping [anchor] at [focal].
  void _applySize(double size, _Anchor anchor, Offset focal) {
    if (_codeWidthRef == null) return;
    setState(() => _size = size);
    final top = anchor.y * size + _padTop - focal.dy;
    _vertical.zoomTo(top.clamp(0, _maxVerticalAt(size)));
    if (!_wrap) {
      final left = anchor.x * size + _gutterAt(size) - focal.dx;
      _horizontal.zoomTo(left.clamp(0, _maxHorizontalAt(size)));
    }
    _showReadout();
  }

  /// Glides the text size to [target] (within the limits), about [focal];
  /// the top left when null.
  void _animateSize(double target, {Offset? focal}) {
    target = target.clamp(_minSize, _maxSizeHere);
    _sizeMotion.stop();
    _sizeFrom = _size;
    _sizeTo = target;
    _sizeFocal = focal ?? Offset.zero;
    _sizeAnchor = _anchorAt(_sizeFocal);
    if (_sizeFrom == _sizeTo) return;
    _sizeMotion.duration = _duration(220);
    _sizeMotion.forward(from: 0).whenCompleteOrCancel(_settleWrapped);
  }

  void _larger() => _animateSize(_sizeTo * _sizeStep);
  void _smaller() => _animateSize(_sizeTo / _sizeStep);
  void _resetSize() => _animateSize(_baseSize);

  /// A wrapped page's extent is only known once laid out: bring a zoom that
  /// overshot it back.
  void _settleWrapped() {
    if (!_wrap) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_vertical.hasClients) return;
      final position = _vertical.position;
      if (position.pixels > position.maxScrollExtent) {
        position.jumpTo(position.maxScrollExtent);
      }
    });
  }

  void _showReadout() {
    // The bar says the size on desktop.
    if (isDesktop) return;
    _readout.value = true;
    _readoutTimer?.cancel();
    _readoutTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted && _pinch == null && _trackpad == null) {
        _readout.value = false;
      }
    });
  }

  // Pinch: read from the raw pointers, so it takes over from a drag the
  // scroll views already won and never competes with selection.

  void _onPointerDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse) return;
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 2) _startPinch();
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    final pinch = _pinch;
    if (pinch == null) return;
    final (a, b) = _pair;
    _focal = (a + b) / 2;
    final scale = (a - b).distance / pinch.span;
    _applySize(
      rubberScale(pinch.size * scale, _minSize, _maxSizeHere),
      pinch.anchor,
      _focal,
    );
  }

  void _onPointerUp(PointerEvent event) {
    if (_pointers.remove(event.pointer) == null) return;
    if (_pointers.isEmpty) {
      // After the scroll views have seen this finger go, so the drag a zoom
      // carried ends without a fling.
      scheduleMicrotask(() {
        if (_pointers.isEmpty) _zooming = false;
      });
    }
    if (_pinch == null) return;
    if (_pointers.length >= 2) {
      // A third finger was down: carry on with the two left.
      _startPinch();
      return;
    }
    _pinch = null;
    _endZoom();
  }

  (Offset, Offset) get _pair {
    final points = _pointers.values.take(2).toList();
    return (points[0], points[1]);
  }

  void _startPinch() {
    _sizeMotion.stop();
    _zooming = true;
    final (a, b) = _pair;
    _focal = (a + b) / 2;
    _pinch = (
      span: math.max(1, (a - b).distance),
      size: _size,
      anchor: _anchorAt(_focal),
    );
    _showReadout();
  }

  /// Springs a size pinched past a limit back to it.
  void _endZoom() {
    _sizeTo = _size;
    final within = _size.clamp(_minSize, _maxSizeHere);
    if (within != _size) {
      _animateSize(within, focal: _focal);
    } else {
      _settleWrapped();
    }
    _showReadout();
  }

  void _onPanZoomStart(PointerPanZoomStartEvent event) {
    _trackpad = (size: _size, anchor: _anchorAt(event.localPosition));
  }

  void _onPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    final start = _trackpad;
    if (start == null) return;
    // A trackpad's two-finger scroll is a pan-zoom too: only a pinch zooms.
    if (!_zooming && (event.scale - 1).abs() < 0.02) return;
    if (!_zooming) _sizeMotion.stop();
    _zooming = true;
    _focal = event.localPosition;
    _applySize(
      rubberScale(start.size * event.scale, _minSize, _maxSizeHere),
      start.anchor,
      _focal,
    );
  }

  void _onPanZoomEnd(PointerPanZoomEndEvent event) {
    _trackpad = null;
    if (!_zooming) return;
    _zooming = false;
    _endZoom();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    _focal = event.localPosition;
    if (event is PointerScrollEvent && _zoomKeyPressed) {
      // The scroll views claim the wheel first when they can still scroll;
      // otherwise this zooms.
      GestureBinding.instance.pointerSignalResolver.register(
        event,
        (event) => _wheelZoom((event as PointerScrollEvent).scrollDelta.dy),
      );
    }
  }

  bool get _zoomKeyPressed =>
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isMetaPressed;

  /// Zooms by a wheel turn of [delta] about the pointer while Ctrl or ⌘ is
  /// held, and says whether it did.
  bool _wheelZoom(double delta) {
    if (!_zoomKeyPressed || delta == 0) return false;
    _sizeMotion.stop();
    final size = (_size * math.exp(-delta / 400)).clamp(_minSize, _maxSizeHere);
    _sizeTo = size;
    _applySize(size, _anchorAt(_focal), _focal);
    _settleWrapped();
    return true;
  }

  // Pulling down to close.

  /// Of a drag of [delta] (down positive) over code that can move [room]
  /// further down, lifts the page by what the code cannot take, or lowers a
  /// lifted page first, and returns what is left to scroll.
  double _pull(double delta, {required double room}) {
    if (!_canPull || _closing) return delta;
    final lift = _lift.value;
    if (lift > 0) {
      _liftMotion.stop();
      _pulling = true;
      final next = lift + delta;
      if (next >= 0) {
        _lift.value = next;
        return 0;
      }
      _lift.value = 0;
      return next;
    }
    if (delta <= room) return delta;
    _pulling = true;
    _lift.value = delta - room;
    return room;
  }

  /// A touch caught the page springing back: the drag carries on from there.
  void _catchLift() {
    if (_closing || !_liftMotion.isAnimating) return;
    _liftMotion.stop();
    _pulling = _lift.value > 0;
  }

  /// The pull let go at [velocity] (down positive): closes, or springs back.
  void _release(double velocity) {
    _pulling = false;
    final lift = _lift.value;
    if (lift <= 0) return;
    final away = lift > _closeDistance
        ? velocity > -_closeVelocity / 2
        : velocity > _closeVelocity;
    _liftMotion.value = lift;
    if (away) {
      _liftMotion.animateTo(
        lift + MediaQuery.sizeOf(context).height / 3,
        duration: _duration(220),
        curve: Curves.easeIn,
      );
      _close();
      return;
    }
    _liftMotion.animateWith(SpringSimulation(_spring, lift, 0, velocity));
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).maybePop().then((popped) {
      if (!popped) _closing = false;
    });
  }

  void _toggleWrap() {
    if (_horizontal.hasClients) _horizontal.jumpTo(0);
    setState(() => _wrap = !_wrap);
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: widget.code));
    showToastOk(context, AppLocalizations.of(context).copied);
  }

  void _scrollBy(ScrollController controller, double by) {
    if (!controller.hasClients) return;
    final position = controller.position;
    final target = (position.pixels + by).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target == position.pixels) return;
    controller.animateTo(
      target,
      duration: _duration(140),
      curve: Curves.easeOutCubic,
    );
  }

  Map<ShortcutActivator, VoidCallback> get _shortcuts {
    final bindings = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.escape): _close,
      const SingleActivator(LogicalKeyboardKey.keyZ, alt: true): _toggleWrap,
    };
    // Keys scroll the code wherever focus is within the viewer.
    final line = _size * _lineHeight;
    final page = math.max(line, _viewport.height - 3 * line);
    for (final (key, controller, by) in [
      (LogicalKeyboardKey.arrowDown, _vertical, line * 3),
      (LogicalKeyboardKey.arrowUp, _vertical, -line * 3),
      (LogicalKeyboardKey.pageDown, _vertical, page),
      (LogicalKeyboardKey.pageUp, _vertical, -page),
      (LogicalKeyboardKey.space, _vertical, page),
      (LogicalKeyboardKey.home, _vertical, double.negativeInfinity),
      (LogicalKeyboardKey.end, _vertical, double.infinity),
      (LogicalKeyboardKey.arrowRight, _horizontal, line * 4),
      (LogicalKeyboardKey.arrowLeft, _horizontal, -line * 4),
    ]) {
      bindings[SingleActivator(key)] = () => _scrollBy(controller, by);
    }
    for (final (key, action) in [
      (LogicalKeyboardKey.equal, _larger),
      (LogicalKeyboardKey.numpadAdd, _larger),
      (LogicalKeyboardKey.minus, _smaller),
      (LogicalKeyboardKey.numpadSubtract, _smaller),
      (LogicalKeyboardKey.digit0, _resetSize),
    ]) {
      bindings[SingleActivator(key)] = action;
      bindings[SingleActivator(key, control: true)] = action;
      bindings[SingleActivator(key, meta: true)] = action;
    }
    return bindings;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final surface = codeSurface(scheme);
    _measure();
    final page = Scaffold(
      key: const Key('code-viewer'),
      backgroundColor: surface,
      appBar: _topBar(context, surface),
      body: Stack(
        children: [
          Positioned.fill(child: _body(context, surface)),
          if (!isDesktop) _sizeReadout(context),
        ],
      ),
    );
    return CallbackShortcuts(
      bindings: _shortcuts,
      child: Focus(
        autofocus: true,
        child: ValueListenableBuilder<double>(
          valueListenable: _lift,
          child: page,
          builder: (context, lift, page) {
            // Lifted, the page turns into a card that shrinks a little and
            // rounds its corners, over the conversation it came from. The
            // same structure at rest, so lifting never rebuilds the page.
            final height = MediaQuery.sizeOf(context).height;
            final t = (lift / (height * 0.6)).clamp(0.0, 1.0);
            return Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: ColoredBox(
                      color: Colors.black.withValues(
                        alpha: lift == 0 ? 0 : 0.35 * (1 - t),
                      ),
                    ),
                  ),
                ),
                Transform.translate(
                  offset: Offset(0, lift),
                  child: Transform.scale(
                    scale: 1 - 0.08 * t,
                    alignment: Alignment.topCenter,
                    child: ClipRRect(
                      clipBehavior: lift == 0 ? Clip.none : Clip.antiAlias,
                      borderRadius: BorderRadius.circular(
                        math.min(lift, 20 + 8 * t),
                      ),
                      child: page,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _body(BuildContext context, Color surface) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    final code = _mono(_size, scheme.onSurface);
    final numbers = _mono(
      _size,
      scheme.onSurfaceVariant.withValues(alpha: 0.55),
    ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final strut = _strut(_size);
    final gutter = _gutterAt(_size);
    _padBottom = 28 + MediaQuery.paddingOf(context).bottom;

    Widget number(int line) => SelectionContainer.disabled(
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.only(right: _gutterGap),
          child: Text(
            _numbered ? '${line + 1}' : '',
            textAlign: TextAlign.right,
            style: numbers,
            strutStyle: strut,
            maxLines: 1,
          ),
        ),
      ),
    );

    Widget row(BuildContext context, int line) {
      final text = Text.rich(
        highlightRange(
          code: widget.code,
          start: _lines.starts[line],
          end: _lines.ends[line],
          runs: _runs.runs,
          base: code,
          brightness: brightness,
          // Upright: italic comments over a CJK fallback look distorted.
          allowItalic: false,
        ),
        strutStyle: strut,
        softWrap: _wrap,
        overflow: TextOverflow.visible,
      );
      final key = Key('code-viewer-line-${line + 1}');
      if (_wrap) {
        return Row(
          key: key,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: gutter, child: number(line)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: _padEnd),
                child: text,
              ),
            ),
          ],
        );
      }
      // The number stays at the left edge while the code scrolls under it.
      return Stack(
        key: key,
        children: [
          Padding(
            padding: EdgeInsets.only(left: gutter),
            child: text,
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: gutter,
            child: _StickyGutter(
              controller: _horizontal,
              surface: surface,
              edge: scheme.outlineVariant,
              child: number(line),
            ),
          ),
        ],
      );
    }

    return Listener(
      key: const Key('code-viewer-body'),
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerUp,
      onPointerPanZoomStart: _onPanZoomStart,
      onPointerPanZoomUpdate: _onPanZoomUpdate,
      onPointerPanZoomEnd: _onPanZoomEnd,
      onPointerHover: (event) => _focal = event.localPosition,
      onPointerSignal: _onPointerSignal,
      // Code reads left to right in any locale; its size is the viewer's
      // own, already scaled.
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery.withNoTextScaling(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _viewport = constraints.biggest;
              final list = ListView.builder(
                controller: _vertical,
                padding: EdgeInsets.only(top: _padTop, bottom: _padBottom),
                itemExtent: _wrap ? null : _size * _lineHeight,
                itemCount: _lines.length,
                itemBuilder: row,
              );
              // One structure either way, so wrapping keeps the scroll.
              final width = _wrap
                  ? _viewport.width
                  : math.max(_viewport.width, _contentWidthAt(_size));
              return Scrollbar(
                controller: _vertical,
                notificationPredicate: (n) =>
                    n.depth == 1 && n.metrics.axis == Axis.vertical,
                child: Scrollbar(
                  controller: _horizontal,
                  notificationPredicate: (n) =>
                      n.depth == 0 && n.metrics.axis == Axis.horizontal,
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(scrollbars: false),
                    child: SelectionArea(
                      child: SingleChildScrollView(
                        controller: _horizontal,
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: width,
                          height: _viewport.height,
                          child: list,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

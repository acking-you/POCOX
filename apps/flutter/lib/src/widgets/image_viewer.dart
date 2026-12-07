import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:pocox/l10n/gen/app_localizations.dart';
import 'package:pocox/src/app_icons.dart';
import 'package:pocox/src/desktop_theme.dart';
import 'package:pocox/src/fonts.dart';
import 'package:pocox/src/image_attachments.dart';
import 'package:pocox/src/widgets/image_viewer_motion.dart';
import 'package:pocox/src/widgets/message_images.dart';
import 'package:pocox/src/widgets/window_title_bar.dart';

part 'image_viewer_chrome.dart';

/// Aspect ratios (width / height) of pictures already decoded somewhere, by
/// their bytes, so the viewer can place a picture the moment it opens instead
/// of after decoding it again.
final _aspects = Expando<double>('image aspect ratio');

/// Remembers [bytes]' aspect ratio once [provider], a picture of them at any
/// resolution, decodes. Owned by one widget, which calls [dispose].
class ImageAspectProbe {
  ImageStream? _stream;
  late final ImageStreamListener _listener = ImageStreamListener(
    _onImage,
    onError: (_, _) {},
  );
  Uint8List? _bytes;

  /// Called after the ratio was first learned.
  VoidCallback? onLearned;

  /// The known aspect ratio of [bytes], if any.
  static double? aspectOf(Uint8List bytes) => _aspects[bytes];

  /// Follows [provider] for [bytes]; a no-op while it already does.
  void watch(BuildContext context, ImageProvider provider, Uint8List bytes) {
    if (_aspects[bytes] != null) return;
    final stream = provider.resolve(createLocalImageConfiguration(context));
    if (stream.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _bytes = bytes;
    _stream = stream..addListener(_listener);
  }

  void _onImage(ImageInfo info, bool _) {
    final bytes = _bytes;
    final image = info.image;
    if (bytes == null || image.width == 0 || image.height == 0) return;
    final known = _aspects[bytes] != null;
    _aspects[bytes] = image.width / image.height;
    if (!known) onLearned?.call();
  }

  /// Stops following.
  void dispose() {
    _stream?.removeListener(_listener);
    _stream = null;
  }
}

/// Fullscreen image viewer.
///
/// The picture grows out of the thumbnail that opened it (a [Hero] when the
/// thumbnail gives a tag) over a black backdrop. Every gesture is the
/// viewer's own, so they hand over to each other the way a photo app's do:
///
/// - A pinch zooms about the fingers, giving like a rubber band past its
///   limits and springing back to them.
/// - A zoomed picture pans with momentum and stays within its own edges;
///   pulled past a side edge, it hands over to the next picture.
/// - At fit, a sideways swipe turns the page and any other drag lifts the
///   picture away: it follows the finger, shrinks, and lets the conversation
///   show through. Let go far or fast enough and it closes (flying back to
///   its thumbnail); otherwise it springs back.
/// - A double-tap zooms in about the tap, or back to fit.
///
/// On touch a tap shows or hides the controls; on desktop a click closes, the
/// wheel zooms about the pointer, and the zoom bar, page arrows and keys
/// (arrows, Escape, `+`, `-`, `0`) stand in for gestures.
class ImageViewerPage extends StatefulWidget {
  /// Creates the viewer over [images] starting at [initialIndex].
  const ImageViewerPage({
    super.key,
    required this.images,
    required this.initialIndex,
    this.heroTags,
  });

  /// Decoded image bytes, in message order.
  final List<Uint8List> images;

  /// Which image to show first.
  final int initialIndex;

  /// One [Hero] tag per image, matching the thumbnails it flies from; null
  /// (or a null entry) opens without one.
  final List<Object?>? heroTags;

  /// Push the viewer over the current route.
  static Future<void> show(
    BuildContext context,
    List<Uint8List> images,
    int initialIndex, {
    List<Object?>? heroTags,
  }) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Navigator.of(context).push(
      PageRouteBuilder<void>(
        // The transcript stays visible behind the backdrop, which fades as
        // the picture is swiped away.
        opaque: false,
        transitionDuration: still
            ? Duration.zero
            : const Duration(milliseconds: 280),
        reverseTransitionDuration: still
            ? Duration.zero
            : const Duration(milliseconds: 240),
        pageBuilder: (_, _, _) => ImageViewerPage(
          images: images,
          initialIndex: initialIndex,
          heroTags: heroTags,
        ),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: child,
        ),
      ),
    );
  }

  @override
  State<ImageViewerPage> createState() => _ImageViewerPageState();
}

/// What the finger currently on the viewer is doing.
enum _Drag {
  /// Nothing.
  none,

  /// Touching, the direction not yet known.
  pending,

  /// Pinching; also one finger left over from a pinch.
  zoom,

  /// Moving a zoomed picture.
  pan,

  /// Turning the page.
  page,

  /// Lifting the picture away to close.
  dismiss,
}

class _ImageViewerPageState extends State<ImageViewerPage>
    with TickerProviderStateMixin {
  late final PageController _pager = PageController(
    initialPage: widget.initialIndex,
  );
  late int _index = widget.initialIndex;

  /// One transform per page; any page but the current one shows at fit.
  final Map<int, ValueNotifier<ViewerTransform>> _views = {};

  /// Zoom steps the buttons and keys walk through. Multiplicative rather than
  /// additive: +25 percentage points is a huge jump at 0.5× and a nudge at 6×.
  static const double _zoomStep = 1.25;
  static const double _maxZoom = 6;

  /// How far a double-tap zooms in, about the tapped point.
  static const double _doubleTapZoom = 2.5;

  /// Distance, or speed away from where it started, at which a lifted
  /// picture closes the viewer when let go.
  static const double _dismissDistance = 110;
  static const double _dismissVelocity = 700;

  /// Sideways speed that turns the page however little it moved.
  static const double _pageVelocity = 400;

  /// The deceleration of a flung zoomed picture: iOS's scroll friction.
  static const double _flingDrag = 0.135;

  static final SpringDescription _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 420,
    ratio: 0.86,
  );

  /// The visible page's glide to a transform: a settle, a double-tap, a
  /// zoom button.
  late final AnimationController _motion;
  ViewerTransform _motionFrom = ViewerTransform.fit;
  ViewerTransform _motionTo = ViewerTransform.fit;

  /// The page the glide moves, which a page turn may since have left.
  int _motionPage = 0;

  /// A zoomed picture coasting after a pan.
  late final Ticker _fling;
  FrictionSimulation? _flingX;
  FrictionSimulation? _flingY;

  /// A lifted picture springing back.
  late final AnimationController _settle;
  Offset _settleFrom = Offset.zero;

  /// How far the picture is lifted away from its place.
  Offset _dismiss = Offset.zero;

  _Drag _drag = _Drag.none;

  /// Whether the gesture lost or gained a finger, so its next start carries
  /// on rather than begins.
  bool _resumed = false;

  /// The fingers on the viewer.
  final Set<int> _pointers = {};

  ViewerTransform _start = ViewerTransform.fit;
  Offset _startFocal = Offset.zero;
  Offset _lastFocal = Offset.zero;
  double _pageStart = 0;
  Offset? _doubleTapAt;

  /// Where the last finger touched down: a drag's way is told from there,
  /// not from where the recogniser noticed it.
  Offset? _downAt;

  /// The size the pages are laid out in, as of the last layout.
  Size _viewport = Size.zero;

  bool _chrome = true;
  bool _closing = false;

  double get _minZoom => isDesktop ? 0.5 : 1;

  ValueNotifier<ViewerTransform> _viewFor(int i) =>
      _views.putIfAbsent(i, () => ValueNotifier(ViewerTransform.fit));

  ViewerTransform get _view => _viewFor(_index).value;
  set _view(ViewerTransform value) => _viewFor(_index).value = value;

  /// Where the visible picture lies at fit.
  Rect get _picture =>
      fittedRect(_viewport, ImageAspectProbe.aspectOf(widget.images[_index]));

  Rect _bounds(double scale) => offsetBounds(_viewport, _picture, scale);

  /// [view] brought within the zoom limits, keeping [focal] in place, and
  /// then within its edges.
  ViewerTransform _settled(ViewerTransform view, {Offset? focal}) {
    final scale = view.scale.clamp(_minZoom, _maxZoom);
    final zoomed = scale == view.scale
        ? view
        : view.zoomedAbout(focal ?? _lastFocal, scale);
    return ViewerTransform(
      scale: scale,
      offset: clampOffset(zoomed.offset, _bounds(scale)),
    );
  }

  Duration _duration(int milliseconds) =>
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
      ? Duration.zero
      : Duration(milliseconds: milliseconds);

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    )..addListener(_onMotion);
    _fling = createTicker(_onFling);
    _settle = AnimationController.unbounded(vsync: this)
      ..addListener(_onSettle)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _dismiss = Offset.zero);
        }
      });
  }

  @override
  void dispose() {
    _motion.dispose();
    _fling.dispose();
    _settle.dispose();
    _pager.dispose();
    for (final view in _views.values) {
      view.dispose();
    }
    super.dispose();
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).maybePop().then((popped) {
      if (!popped) _closing = false;
    });
  }

  void _stopMotion() {
    _motion.stop();
    _fling.stop();
    _settle.stop();
  }

  /// Glides the visible page to [target].
  void _animateTo(ViewerTransform target) {
    _motionPage = _index;
    _motionFrom = _view;
    _motionTo = target;
    if (_motionFrom == target) return;
    _motion.duration = _duration(280);
    _motion.forward(from: 0);
  }

  void _onMotion() {
    final t = Curves.easeOutCubic.transform(_motion.value);
    _viewFor(_motionPage).value = ViewerTransform.lerp(
      _motionFrom,
      _motionTo,
      t,
    );
    // The zoom bar and paging read the scale.
    if (_motion.isCompleted) setState(() {});
  }

  void _setZoom(double target) {
    _stopMotion();
    final centre = _viewport.center(Offset.zero);
    final scale = target.clamp(_minZoom, _maxZoom);
    _animateTo(_settled(_view.zoomedAbout(centre, scale), focal: centre));
  }

  /// Double-tap: zoom in about the tapped point, or back to fit.
  void _onDoubleTap() {
    _stopMotion();
    if ((_view.scale - 1).abs() > 0.01) {
      _animateTo(ViewerTransform.fit);
      return;
    }
    final at = _doubleTapAt ?? _viewport.center(Offset.zero);
    _animateTo(_settled(_view.zoomedAbout(at, _doubleTapZoom), focal: at));
  }

  void _onTap() {
    // A mouse has no swipe to close with, so a click does; a touch screen
    // keeps the tap for the controls, the way photo viewers do.
    if (isDesktop) {
      _close();
    } else {
      setState(() => _chrome = !_chrome);
    }
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final scroll = event as PointerScrollEvent;
      _stopMotion();
      final scale = (_view.scale * math.exp(-scroll.scrollDelta.dy / 300))
          .clamp(_minZoom, _maxZoom);
      final at = scroll.localPosition;
      setState(() => _view = _settled(_view.zoomedAbout(at, scale), focal: at));
    });
  }

  void _onScaleStart(ScaleStartDetails details) {
    _stopMotion();
    final twoFingers = details.pointerCount >= 2;
    final position = _pager.position;
    // A finger catches a page that is still sliding; a pinch lets it land.
    if (!twoFingers && position.isScrollingNotifier.value) {
      _pager.jumpTo(position.pixels);
    }
    _start = _view;
    _startFocal = details.localFocalPoint;
    _lastFocal = details.localFocalPoint;
    _pageStart = position.pixels;
    final resumed = _resumed;
    _resumed = false;
    _drag = switch ((twoFingers, resumed)) {
      (true, _) => _Drag.zoom,
      (false, false) => _Drag.pending,
      // One finger left over from a pinch moves what the pinch left.
      (false, true) => _start.zoomedIn ? _Drag.pan : _Drag.zoom,
    };
  }

  /// Whether the pager rests between two pages.
  bool get _betweenPages {
    final width = _viewport.width;
    if (width == 0) return false;
    final page = _pager.position.pixels / width;
    return (page - page.round()).abs() > 0.001;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    _lastFocal = details.localFocalPoint;
    final delta = details.localFocalPoint - _startFocal;
    if (_drag == _Drag.pending) {
      final way = details.localFocalPoint - (_downAt ?? _startFocal);
      // Which way is not known until the finger has gone some way.
      if (way == Offset.zero) return;
      final between = _betweenPages;
      _drag = switch (_start) {
        _ when between => _Drag.page,
        ViewerTransform(zoomedIn: true) => _Drag.pan,
        _ when way.dx.abs() >= way.dy.abs() => _Drag.page,
        _ => _Drag.dismiss,
      };
    }
    switch (_drag) {
      case _Drag.zoom:
        final scale = rubberScale(
          _start.scale * details.scale,
          _minZoom,
          _maxZoom,
        );
        final anchor = _start.toContent(_startFocal);
        _view = ViewerTransform(
          scale: scale,
          offset: details.localFocalPoint - anchor * scale,
        );
      case _Drag.pan:
        _pan(_start.offset + delta);
      case _Drag.page:
        _pager.jumpTo(_rubberPage(_pageStart - delta.dx));
      case _Drag.dismiss:
        setState(() => _dismiss = delta);
      case _Drag.none || _Drag.pending:
        break;
    }
  }

  /// Moves a zoomed picture to [raw], within its edges: past the top or the
  /// bottom it gives like a rubber band, and past a side the next picture
  /// that way starts to come in.
  void _pan(Offset raw) {
    final bounds = _bounds(_start.scale);
    final inside = clampOffset(raw, bounds);
    final over = raw - inside;
    final last = widget.images.length - 1;
    final towardNext = over.dx < 0 && _index < last;
    final towardPrevious = over.dx > 0 && _index > 0;
    var x = inside.dx;
    if (towardNext || towardPrevious) {
      _pager.jumpTo(_pageStart - over.dx);
    } else {
      x += rubberBand(over.dx, _viewport.width);
      if (_pager.position.pixels != _pageStart) _pager.jumpTo(_pageStart);
    }
    _view = ViewerTransform(
      scale: _start.scale,
      offset: Offset(x, inside.dy + rubberBand(over.dy, _viewport.height)),
    );
  }

  /// [pixels] of the pager, giving like a rubber band before the first page
  /// and after the last.
  double _rubberPage(double pixels) {
    final width = _viewport.width;
    final end = (widget.images.length - 1) * width;
    if (pixels < 0) return rubberBand(pixels, width);
    if (pixels > end) return end + rubberBand(pixels - end, width);
    return pixels;
  }

  void _onPointerDown(PointerDownEvent event) {
    // A first finger starts afresh; one more joins what is going on.
    if (_pointers.isEmpty) _resumed = false;
    _pointers.add(event.pointer);
    _downAt = event.localPosition;
  }

  void _onPointerGone(PointerEvent event) => _pointers.remove(event.pointer);

  void _onScaleEnd(ScaleEndDetails details) {
    // The recogniser ends a gesture whenever a finger comes or goes; when
    // two lift one by one it ends only once, as the first does. So every end
    // settles, and a finger that stays on picks up from there.
    final more = details.pointerCount > 0;
    _resumed = more;
    final drag = _drag;
    _drag = _Drag.none;
    final velocity = details.velocity.pixelsPerSecond;
    switch (drag) {
      case _Drag.zoom:
        _animateTo(_settled(_view));
      case _Drag.pan:
        final settled = _settled(_view);
        if (_pager.position.pixels != _pageStart) {
          // Settle this picture before the page turn makes another current.
          _animateTo(settled);
          _settlePage(velocity.dx);
        } else if (settled != _view) {
          _animateTo(settled);
        } else {
          _flingFrom(velocity);
        }
      case _Drag.page:
        _settlePage(velocity.dx);
      case _Drag.dismiss:
        final away =
            velocity.distance > _dismissVelocity &&
            velocity.dx * _dismiss.dx + velocity.dy * _dismiss.dy > 0;
        // A second finger means a pinch, not a throw.
        if (!more && (_dismiss.distance > _dismissDistance || away)) {
          _close();
        } else {
          _settleBack();
        }
      case _Drag.none || _Drag.pending:
        break;
    }
    // Nothing leaves the pager between two pages.
    if (drag != _Drag.page && drag != _Drag.pan && _betweenPages) {
      _settlePage(0);
    }
    setState(() {});
  }

  void _flingFrom(Offset velocity) {
    if (velocity.distance < 50) return;
    final from = _view.offset;
    _flingX = FrictionSimulation(_flingDrag, from.dx, velocity.dx);
    _flingY = FrictionSimulation(_flingDrag, from.dy, velocity.dy);
    _fling.start();
  }

  void _onFling(Duration elapsed) {
    final x = _flingX;
    final y = _flingY;
    if (x == null || y == null) return;
    final t = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final raw = Offset(x.x(t), y.x(t));
    final inside = clampOffset(raw, _bounds(_view.scale));
    _view = ViewerTransform(scale: _view.scale, offset: inside);
    // An axis stops at its edge or once it has coasted to rest.
    final xDone = x.isDone(t) || raw.dx != inside.dx;
    final yDone = y.isDone(t) || raw.dy != inside.dy;
    if (xDone && yDone) _fling.stop();
  }

  void _settleBack() {
    _settleFrom = _dismiss;
    if (_settleFrom == Offset.zero) return;
    _settle.animateWith(SpringSimulation(_spring, 1, 0, 0));
  }

  void _onSettle() => setState(() => _dismiss = _settleFrom * _settle.value);

  /// Lets go of the pager: flung, on to the next page the way it was
  /// flung; else to the one mostly in view.
  void _settlePage(double velocity) {
    final width = _viewport.width;
    if (width == 0) return;
    final page = _pager.position.pixels / width;
    final target = switch (velocity) {
      < -_pageVelocity => page.ceil(),
      > _pageVelocity => page.floor(),
      _ => page.round(),
    };
    _goToPage(target.clamp(0, widget.images.length - 1));
  }

  void _goToPage(int target) {
    final left = _index;
    if (target != left) setState(() => _index = target);
    _pager
        .animateToPage(
          target,
          duration: _duration(300),
          curve: Curves.easeOutCubic,
        )
        .then((_) {
          // The page left behind opens at fit next time; reset once it is
          // out of sight.
          if (mounted && left != _index) {
            if (_motionPage == left) _motion.stop();
            _viewFor(left).value = ViewerTransform.fit;
          }
        });
  }

  void _turnPage(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= widget.images.length) return;
    _stopMotion();
    _goToPage(next);
  }

  Future<void> _save() {
    final bytes = widget.images[_index];
    // Sniff the real container (small GIF/WebP originals pass through
    // byte-identical) so the suggested extension is honest.
    return saveImageBytes(
      context,
      bytes,
      suggestedName: 'image-${_index + 1}.${sniffImageExtension(bytes)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    // How far the picture is lifted, from 0 in place to 1 at half the height.
    final lifted = height == 0
        ? 0.0
        : (_dismiss.distance / (height / 2)).clamp(0.0, 1.0);
    final chrome = _chrome && _dismiss == Offset.zero;
    final count = widget.images.length;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _turnPage(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _turnPage(1),
        const SingleActivator(LogicalKeyboardKey.equal): () =>
            _setZoom(_view.scale * _zoomStep),
        const SingleActivator(LogicalKeyboardKey.minus): () =>
            _setZoom(_view.scale / _zoomStep),
        const SingleActivator(LogicalKeyboardKey.digit0): () => _setZoom(1),
      },
      child: Focus(
        autofocus: true,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: Material(
            type: MaterialType.transparency,
            child: Stack(
              children: [
                Positioned.fill(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 1 - lifted),
                  ),
                ),
                Positioned.fill(child: _stage(lifted)),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: _Chrome(visible: chrome, child: _topBar(context)),
                ),
                if (isDesktop && count > 1) ...[
                  _pageArrow(context, chrome, forward: false),
                  _pageArrow(context, chrome, forward: true),
                ],
                if (isDesktop)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 24,
                    child: _Chrome(
                      visible: chrome,
                      child: Center(child: _zoomBar()),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The pages and every gesture on them. A lifted picture follows the
  /// finger and shrinks as it goes.
  Widget _stage(double lifted) => LayoutBuilder(
    builder: (context, constraints) {
      _viewport = constraints.biggest;
      return Listener(
        onPointerDown: _onPointerDown,
        onPointerUp: _onPointerGone,
        onPointerCancel: _onPointerGone,
        onPointerSignal: isDesktop ? _onPointerSignal : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _onTap,
          onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
          onDoubleTap: _onDoubleTap,
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          child: Transform.translate(
            offset: _dismiss,
            child: Transform.scale(scale: 1 - lifted * 0.25, child: _pages()),
          ),
        ),
      );
    },
  );

  Widget _pages() => PageView.builder(
    controller: _pager,
    // The viewer's own gestures turn the pages.
    physics: const NeverScrollableScrollPhysics(),
    itemCount: widget.images.length,
    itemBuilder: (context, i) => ValueListenableBuilder<ViewerTransform>(
      valueListenable: _viewFor(i),
      builder: (context, view, child) => Transform(
        key: Key('image-viewer-$i'),
        transform: view.matrix,
        child: child,
      ),
      child: _ViewerImage(
        bytes: widget.images[i],
        heroTag: widget.heroTags?.elementAtOrNull(i),
      ),
    ),
  );
}

/// One picture, fitted to the viewport. Once its proportions are known it
/// sits in a box of exactly its shape, so the hero flight from a square
/// thumbnail reshapes the frame smoothly instead of letterboxing inside it.
class _ViewerImage extends StatefulWidget {
  const _ViewerImage({required this.bytes, this.heroTag});

  final Uint8List bytes;
  final Object? heroTag;

  @override
  State<_ViewerImage> createState() => _ViewerImageState();
}

class _ViewerImageState extends State<_ViewerImage> {
  final ImageAspectProbe _probe = ImageAspectProbe();

  @override
  void initState() {
    super.initState();
    _probe.onLearned = () {
      if (mounted) setState(() {});
    };
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _probe.watch(context, MemoryImage(widget.bytes), widget.bytes);
  }

  @override
  void didUpdateWidget(_ViewerImage old) {
    super.didUpdateWidget(old);
    if (old.bytes != widget.bytes) {
      _probe.watch(context, MemoryImage(widget.bytes), widget.bytes);
    }
  }

  @override
  void dispose() {
    _probe.dispose();
    super.dispose();
  }

  Widget _broken(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            AppIcons.broken_image_outlined,
            color: Colors.white70,
            size: 48,
          ),
          const SizedBox(height: 8),
          Text(
            l10n.imageLoadFailed,
            style: const TextStyle(color: Colors.white70),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final aspect = ImageAspectProbe.aspectOf(widget.bytes);
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.biggest;
        final box = fittedRect(viewport, aspect).size;
        Widget picture = Image.memory(
          widget.bytes,
          width: box.width,
          height: box.height,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (context, _, _) => _broken(context),
        );
        final tag = widget.heroTag;
        if (tag != null) {
          picture = Hero(
            tag: tag,
            flightShuttleBuilder: (_, animation, _, _, _) => heroShuttle(
              widget.bytes,
              animation,
              // Until the shape is known the frame is the whole viewport, so
              // cropping to it would cut the picture.
              fit: aspect == null ? BoxFit.contain : BoxFit.cover,
            ),
            child: picture,
          );
        }
        return Center(child: picture);
      },
    );
  }
}

/// What flies between a thumbnail and the viewer: the picture filling the
/// frame, its corners rounding as it lands back in the thumbnail.
Widget heroShuttle(
  Uint8List bytes,
  Animation<double> animation, {
  BoxFit fit = BoxFit.cover,
}) => AnimatedBuilder(
  animation: animation,
  builder: (context, _) => ClipRRect(
    borderRadius: BorderRadius.circular(
      kAttachmentTileRadius * (1 - animation.value),
    ),
    child: Image.memory(bytes, fit: fit, gaplessPlayback: true),
  ),
);

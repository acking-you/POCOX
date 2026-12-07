import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pocox/l10n/gen/app_localizations.dart';
import 'package:pocox/src/app_icons.dart';
import 'package:pocox/src/desktop_theme.dart';
import 'package:pocox/src/fonts.dart';
import 'package:pocox/src/image_attachments.dart';
import 'package:pocox/src/widgets/message_images.dart';
import 'package:pocox/src/widgets/window_title_bar.dart';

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
/// thumbnail gives a tag) over a backdrop the transcript shows through while
/// it fades. Swipe sideways between a message's images, pinch or double-tap to
/// zoom (a zoomed picture pans instead of paging), swipe down to close. A tap
/// shows or hides the controls on touch screens; on desktop a click closes,
/// and the zoom bar, arrow keys and Escape stand in for gestures.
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

class _ImageViewerPageState extends State<ImageViewerPage>
    with TickerProviderStateMixin {
  late final PageController _pager = PageController(
    initialPage: widget.initialIndex,
  );
  late int _index = widget.initialIndex;

  // One controller per page, so the −/+ buttons, the pinch and the double-tap
  // drive the same transform.
  final Map<int, TransformationController> _zoom = {};

  /// Zoom steps the buttons walk through. Multiplicative rather than additive:
  /// +25 percentage points is a huge jump at 0.5× and a nudge at 6×.
  static const double _zoomStep = 1.25;
  static const double _minZoom = 0.5;
  static const double _maxZoom = 6;

  /// How far a double-tap zooms in, about the tapped point.
  static const double _doubleTapZoom = 2.5;

  /// Swipe distance, or speed, that closes the viewer on release.
  static const double _dismissDistance = 120;
  static const double _dismissVelocity = 800;

  late final AnimationController _zoomMotion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<Matrix4>? _zoomTween;

  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  )..addListener(_onSettle);
  double _settleFrom = 0;

  /// Vertical offset of the picture being swiped away.
  double _dismissOffset = 0;
  bool _dismissing = false;
  Offset? _doubleTapAt;
  bool _chrome = true;
  bool _closing = false;

  TransformationController _controllerFor(int i) =>
      _zoom.putIfAbsent(i, TransformationController.new);

  @override
  void initState() {
    super.initState();
    _zoomMotion.addListener(() {
      final tween = _zoomTween;
      if (tween != null) _controllerFor(_index).value = tween.value;
    });
    _zoomMotion.addStatusListener((status) {
      // Paging and panning follow the zoom the motion settled on.
      if (status == AnimationStatus.completed && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _zoomMotion.dispose();
    _settle.dispose();
    _pager.dispose();
    for (final c in _zoom.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Current scale of the visible page (the matrix is uniform-scale only —
  /// InteractiveViewer never shears — so the x-scale IS the zoom).
  double get _scale => _controllerFor(_index).value.getMaxScaleOnAxis();

  /// Whether the visible page is magnified, so a drag pans it.
  bool get _zoomedIn => _scale > 1.01;

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).maybePop().then((popped) {
      if (!popped) _closing = false;
    });
  }

  void _setZoom(double target) {
    final next = target.clamp(_minZoom, _maxZoom);
    // Scale about the viewport centre, which is what the buttons imply — the
    // default origin is the top-left, which would walk the image off-screen.
    final box = context.findRenderObject() as RenderBox?;
    final size = box?.size ?? Size.zero;
    _zoomMotion.stop();
    _controllerFor(_index).value = Matrix4.identity()
      ..translateByDouble(size.width / 2, size.height / 2, 0, 1)
      ..scaleByDouble(next, next, next, 1)
      ..translateByDouble(-size.width / 2, -size.height / 2, 0, 1);
    setState(() {});
  }

  /// Glides the visible page to [target].
  void _animateZoom(Matrix4 target) {
    final controller = _controllerFor(_index);
    _zoomTween = Matrix4Tween(
      begin: controller.value,
      end: target,
    ).animate(CurvedAnimation(parent: _zoomMotion, curve: Curves.easeOutCubic));
    _zoomMotion.forward(from: 0);
  }

  /// Double-tap: zoom in about the tapped point, or back out.
  void _onDoubleTap() {
    if (_zoomedIn) {
      _animateZoom(Matrix4.identity());
      return;
    }
    final at = _doubleTapAt ?? Offset.zero;
    _animateZoom(
      Matrix4.identity()
        ..translateByDouble(at.dx, at.dy, 0, 1)
        ..scaleByDouble(_doubleTapZoom, _doubleTapZoom, _doubleTapZoom, 1)
        ..translateByDouble(-at.dx, -at.dy, 0, 1),
    );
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

  void _onInteractionStart(ScaleStartDetails details) {
    _zoomMotion.stop();
    _settle.stop();
    _dismissing = !_zoomedIn && details.pointerCount == 1;
  }

  void _onInteractionUpdate(ScaleUpdateDetails details) {
    if (!_dismissing) return;
    if (details.pointerCount != 1) {
      // A second finger turned the swipe into a pinch.
      _dismissing = false;
      _settleBack();
      return;
    }
    setState(() => _dismissOffset += details.focalPointDelta.dy);
  }

  void _onInteractionEnd(ScaleEndDetails details) {
    if (_dismissing) {
      _dismissing = false;
      final speed = details.velocity.pixelsPerSecond.dy;
      final flung =
          speed.abs() > _dismissVelocity && speed.sign == _dismissOffset.sign;
      if (_dismissOffset.abs() > _dismissDistance || flung) {
        _close();
      } else {
        _settleBack();
      }
      return;
    }
    // A pinch below fit springs back on touch screens; desktop zooms out on
    // purpose with the bar.
    if (!isDesktop && _scale < 1) _animateZoom(Matrix4.identity());
    setState(() {});
  }

  void _settleBack() {
    _settleFrom = _dismissOffset;
    _settle.forward(from: 0);
  }

  void _onSettle() {
    final t = Curves.easeOutCubic.transform(_settle.value);
    setState(() => _dismissOffset = _settleFrom * (1 - t));
  }

  void _turnPage(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= widget.images.length) return;
    _pager.animateToPage(
      next,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _onPageChanged(int index) {
    // The page left behind opens at fit next time.
    _controllerFor(_index).value = Matrix4.identity();
    setState(() => _index = index);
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
    final progress = height == 0
        ? 0.0
        : (_dismissOffset.abs() / (height / 2)).clamp(0.0, 1.0);
    final chrome = _chrome && _dismissOffset == 0;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _turnPage(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _turnPage(1),
      },
      child: Focus(
        autofocus: true,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Stack(
              children: [
                Positioned.fill(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 1 - progress * 0.85),
                  ),
                ),
                Positioned.fill(
                  child: Transform.translate(
                    offset: Offset(0, _dismissOffset),
                    child: Transform.scale(
                      scale: 1 - progress * 0.2,
                      child: _pages(),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: _Chrome(visible: chrome, child: _topBar(context)),
                ),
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

  Widget _pages() => PageView.builder(
    controller: _pager,
    // A magnified picture pans; paging waits until it is back at fit.
    physics: _zoomedIn ? const NeverScrollableScrollPhysics() : null,
    itemCount: widget.images.length,
    onPageChanged: _onPageChanged,
    itemBuilder: (context, i) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _onTap,
      onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
      onDoubleTap: _onDoubleTap,
      child: InteractiveViewer(
        key: Key('image-viewer-$i'),
        transformationController: _controllerFor(i),
        minScale: _minZoom,
        maxScale: _maxZoom,
        // At fit a one-finger drag is a swipe to close, not a pan.
        panEnabled: i == _index && _zoomedIn,
        onInteractionStart: _onInteractionStart,
        onInteractionUpdate: _onInteractionUpdate,
        onInteractionEnd: _onInteractionEnd,
        child: _ViewerImage(
          bytes: widget.images[i],
          heroTag: widget.heroTags?.elementAtOrNull(i),
        ),
      ),
    ),
  );

  Widget _topBar(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // The viewer fills the window, so it needs the app's own title bar rather
    // than a bare AppBar: on macOS that insets the close button past the
    // native traffic lights, and on Windows — where TitleBarStyle.hidden
    // removed the native caption buttons — it redraws minimise/maximise/close.
    final bar = WindowTitleBar(
      backgroundColor: Colors.black.withValues(alpha: 0.4),
      foregroundColor: Colors.white,
      leading: IconButton(
        key: const Key('image-viewer-close'),
        tooltip: l10n.imageViewerClose,
        icon: const Icon(AppIcons.close),
        onPressed: _close,
      ),
      title: widget.images.length > 1
          ? Text('${_index + 1}/${widget.images.length}')
          : null,
      actions: [
        if (canSaveImages)
          IconButton(
            key: const Key('image-save-btn'),
            tooltip: l10n.imageSave,
            icon: const Icon(AppIcons.download_outlined),
            onPressed: _save,
          ),
      ],
    );
    // Floating over the picture rather than in a Scaffold slot, so it is
    // given the height a Scaffold would give it, status bar included.
    return SizedBox(
      height: bar.preferredSize.height + MediaQuery.paddingOf(context).top,
      child: bar,
    );
  }

  /// The floating −/percentage/+ pill. Tapping the readout resets to 100%,
  /// which is the fastest way back after over-zooming.
  Widget _zoomBar() {
    final scale = _scale;
    return Material(
      key: const Key('image-zoom-bar'),
      color: Colors.black.withValues(alpha: 0.62),
      shape: const StadiumBorder(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _zoomButton(
              buttonKey: const Key('image-zoom-out'),
              icon: AppIcons.remove,
              // Disabled at the stop rather than silently doing nothing, so the
              // control says where the limit is.
              onPressed: scale <= _minZoom + 0.001
                  ? null
                  : () => _setZoom(scale / _zoomStep),
            ),
            InkWell(
              mouseCursor: clickable,
              key: const Key('image-zoom-reset'),
              customBorder: const StadiumBorder(),
              onTap: () => _setZoom(1),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text(
                  '${(scale * 100).round()}%',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    // A fixed width stops the pill resizing as the number goes
                    // 98% → 100% → 125% mid-pinch.
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            _zoomButton(
              buttonKey: const Key('image-zoom-in'),
              icon: AppIcons.add,
              onPressed: scale >= _maxZoom - 0.001
                  ? null
                  : () => _setZoom(scale * _zoomStep),
            ),
          ],
        ),
      ),
    );
  }

  Widget _zoomButton({
    required Key buttonKey,
    required IconData icon,
    required VoidCallback? onPressed,
  }) => IconButton(
    key: buttonKey,
    icon: Icon(icon, size: 18),
    color: Colors.white,
    disabledColor: Colors.white30,
    visualDensity: VisualDensity.compact,
    onPressed: onPressed,
  );
}

/// Controls that fade out of the way, and stop taking taps while hidden.
class _Chrome extends StatelessWidget {
  const _Chrome({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      child: child,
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
        final box = aspect == null ? viewport : _fitted(aspect, viewport);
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

/// The largest box of [aspect] that fits [viewport].
Size _fitted(double aspect, Size viewport) {
  if (!viewport.isFinite || viewport.isEmpty) return viewport;
  final width = math.min(viewport.width, viewport.height * aspect);
  return Size(width, width / aspect);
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

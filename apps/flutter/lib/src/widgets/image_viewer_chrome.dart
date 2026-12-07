part of 'image_viewer.dart';

/// The viewer's controls: frosted buttons that float over the picture, so
/// nothing but the picture fills the screen.
extension _ViewerChrome on _ImageViewerPageState {
  Widget _topBar(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final count = widget.images.length;
    // The viewer fills the window, so it needs the app's own title bar rather
    // than a bare AppBar: on macOS that insets the close button past the
    // native traffic lights, and on Windows — where TitleBarStyle.hidden
    // removed the native caption buttons — it redraws minimise/maximise/close.
    final bar = WindowTitleBar(
      backgroundColor: Colors.transparent,
      foregroundColor: Colors.white,
      centerTitle: true,
      automaticallyImplyLeading: false,
      leading: Center(
        child: _GlassButton(
          buttonKey: const Key('image-viewer-close'),
          tooltip: l10n.imageViewerClose,
          icon: AppIcons.close,
          onPressed: _close,
        ),
      ),
      title: count > 1
          ? _GlassPill(
              key: const Key('image-viewer-counter'),
              child: Text(
                '${_index + 1} / $count',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            )
          : null,
      actions: [
        if (canSaveImages)
          _GlassButton(
            buttonKey: const Key('image-save-btn'),
            tooltip: l10n.imageSave,
            icon: AppIcons.download_outlined,
            onPressed: _save,
          ),
        const SizedBox(width: 8),
      ],
    );
    // Floating over the picture rather than in a Scaffold slot, so it is
    // given the height a Scaffold would give it, status bar included, over
    // a shade that keeps it legible on a bright picture.
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x66000000), Color(0x00000000)],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: SizedBox(
          height: bar.preferredSize.height + MediaQuery.paddingOf(context).top,
          child: bar,
        ),
      ),
    );
  }

  /// A desktop's way to the picture before or after this one, at the side
  /// it is on; gone at either end.
  Widget _pageArrow(
    BuildContext context,
    bool chrome, {
    required bool forward,
  }) {
    final material = MaterialLocalizations.of(context);
    final there = forward ? _index < widget.images.length - 1 : _index > 0;
    final button = _Chrome(
      visible: chrome && there,
      child: _GlassButton(
        buttonKey: Key(forward ? 'image-viewer-next' : 'image-viewer-prev'),
        tooltip: forward
            ? material.nextPageTooltip
            : material.previousPageTooltip,
        icon: forward ? AppIcons.chevron_right : AppIcons.chevron_left,
        size: 44,
        onPressed: () => _turnPage(forward ? 1 : -1),
      ),
    );
    return Positioned(
      top: 0,
      bottom: 0,
      left: forward ? null : 16,
      right: forward ? 16 : null,
      child: Center(child: button),
    );
  }

  /// The floating −/percentage/+ pill. Tapping the readout resets to 100%,
  /// which is the fastest way back after over-zooming.
  Widget _zoomBar() => ValueListenableBuilder<ViewerTransform>(
    valueListenable: _viewFor(_index),
    builder: (context, view, _) {
      final scale = view.scale;
      return _GlassPill(
        key: const Key('image-zoom-bar'),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _zoomButton(
              buttonKey: const Key('image-zoom-out'),
              icon: AppIcons.remove,
              // Disabled at the stop rather than silently doing nothing, so
              // the control says where the limit is.
              onPressed: scale <= _minZoom + 0.001
                  ? null
                  : () => _setZoom(scale / _ImageViewerPageState._zoomStep),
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
                    // A fixed width stops the pill resizing as the number
                    // goes 98% → 100% → 125% mid-pinch.
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            _zoomButton(
              buttonKey: const Key('image-zoom-in'),
              icon: AppIcons.add,
              onPressed: scale >= _ImageViewerPageState._maxZoom - 0.001
                  ? null
                  : () => _setZoom(scale * _ImageViewerPageState._zoomStep),
            ),
          ],
        ),
      );
    },
  );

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

/// Frosted glass over the picture: what is behind it blurred and darkened,
/// under a hairline edge.
class _Glass extends StatelessWidget {
  const _Glass({required this.shape, required this.child});

  final OutlinedBorder shape;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final edge = shape.copyWith(
      side: BorderSide(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
    );
    return ClipPath(
      clipper: ShapeBorderClipper(shape: shape),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: Colors.black.withValues(alpha: 0.36),
            shape: edge,
          ),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}

/// A round frosted button.
class _GlassButton extends StatelessWidget {
  const _GlassButton({
    required this.buttonKey,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.size = 40,
  });

  final Key buttonKey;
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => _Glass(
    shape: const CircleBorder(),
    child: SizedBox.square(
      dimension: size,
      child: IconButton(
        key: buttonKey,
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        icon: Icon(icon, size: 20),
        color: Colors.white,
        disabledColor: Colors.white30,
        onPressed: onPressed,
      ),
    ),
  );
}

/// A frosted pill: the page count, the zoom bar.
class _GlassPill extends StatelessWidget {
  const _GlassPill({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => _Glass(
    shape: const StadiumBorder(),
    child: Padding(padding: padding, child: child),
  );
}

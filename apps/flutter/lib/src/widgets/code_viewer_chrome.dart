part of 'code_viewer.dart';

/// The viewer's controls: a bar on the code's own surface that says what the
/// code is, and a readout of the text size while it changes.
extension _ViewerChrome on _CodeViewerPageState {
  PreferredSizeWidget _topBar(BuildContext context, Color surface) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final title =
        widget.title ?? (widget.language.isEmpty ? 'text' : widget.language);
    final details = [
      if (widget.language.isNotEmpty && widget.language != title)
        widget.language,
      l10n.codeViewerLines(_lines.length),
    ].join(' · ');
    final centered = isMacDesktop;
    // The app's own title bar: on macOS it clears the traffic lights, and on
    // Windows it redraws the caption buttons the hidden title bar lost.
    final bar = WindowTitleBar(
      backgroundColor: surface,
      foregroundColor: scheme.onSurface,
      automaticallyImplyLeading: false,
      leading: IconButton(
        key: const Key('code-viewer-close'),
        tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
        icon: const Icon(AppIcons.close, size: 20),
        onPressed: _close,
      ),
      titleSpacing: 0,
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: centered
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Text(
            title,
            key: const Key('code-viewer-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          Text(
            details,
            key: const Key('code-viewer-details'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
      actions: [
        if (isDesktop) ..._sizeControls(context),
        _barButton(
          context,
          buttonKey: const Key('code-viewer-wrap'),
          tooltip: l10n.codeViewerWrap,
          icon: AppIcons.wrap_text,
          selected: _wrap,
          onPressed: _toggleWrap,
        ),
        _barButton(
          context,
          buttonKey: const Key('code-viewer-copy'),
          tooltip: l10n.copy,
          icon: AppIcons.copy,
          onPressed: _copy,
        ),
        const SizedBox(width: 8),
      ],
    );
    // A hairline under the bar once the code scrolls beneath it.
    return PreferredSize(
      preferredSize: bar.preferredSize,
      child: Stack(
        children: [
          Positioned.fill(child: bar),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _ScrolledEdge(
              controller: _vertical,
              color: scheme.outlineVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _barButton(
    BuildContext context, {
    required Key buttonKey,
    required String tooltip,
    required IconData icon,
    required VoidCallback onPressed,
    bool? selected,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      key: buttonKey,
      tooltip: tooltip,
      isSelected: selected,
      icon: Icon(icon, size: 20),
      color: scheme.onSurface,
      selectedIcon: Icon(icon, size: 20, color: scheme.primary),
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary.withValues(alpha: 0.12)
              : null,
        ),
      ),
      onPressed: onPressed,
    );
  }

  /// A desktop's −/percentage/+ for the text size; the percentage resets it.
  List<Widget> _sizeControls(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final target = _sizeTo;
    return [
      IconButton(
        key: const Key('code-viewer-smaller'),
        tooltip: l10n.codeViewerSmaller,
        icon: const Icon(AppIcons.remove, size: 18),
        color: scheme.onSurface,
        visualDensity: VisualDensity.compact,
        // Disabled at the stop, so the control says where the limit is.
        onPressed: target <= _CodeViewerPageState._minSize + 0.01
            ? null
            : _smaller,
      ),
      Tooltip(
        message: l10n.codeViewerResetSize,
        child: TextButton(
          key: const Key('code-viewer-reset'),
          style: TextButton.styleFrom(
            foregroundColor: scheme.onSurface,
            minimumSize: const Size(52, 32),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            visualDensity: VisualDensity.compact,
          ),
          onPressed: _resetSize,
          child: Text(
            _percent,
            style: const TextStyle(
              fontSize: 12.5,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
      IconButton(
        key: const Key('code-viewer-larger'),
        tooltip: l10n.codeViewerLarger,
        icon: const Icon(AppIcons.add, size: 18),
        color: scheme.onSurface,
        visualDensity: VisualDensity.compact,
        onPressed: target >= _maxSizeHere - 0.01 ? null : _larger,
      ),
      const SizedBox(width: 8),
    ];
  }

  String get _percent => '${(_size / _baseSize * 100).round()}%';

  /// The size as a pinch changes it, over the code; tapping it resets.
  Widget _sizeReadout(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final percent = _percent;
    return Positioned(
      top: 12,
      left: 0,
      right: 0,
      child: Center(
        child: ValueListenableBuilder<bool>(
          valueListenable: _readout,
          builder: (context, visible, _) => IgnorePointer(
            ignoring: !visible,
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: Material(
                key: const Key('code-viewer-size'),
                color: scheme.inverseSurface.withValues(alpha: 0.92),
                shape: const StadiumBorder(),
                elevation: 2,
                child: InkWell(
                  mouseCursor: clickable,
                  customBorder: const StadiumBorder(),
                  onTap: _resetSize,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    child: Text(
                      percent,
                      style: TextStyle(
                        color: scheme.onInverseSurface,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A hairline that shows once [controller] has scrolled.
class _ScrolledEdge extends StatelessWidget {
  const _ScrolledEdge({required this.controller, required this.color});

  final ScrollController controller;
  final Color color;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final scrolled = controller.hasClients && controller.offset > 0.5;
      return AnimatedOpacity(
        opacity: scrolled ? 1 : 0,
        duration: const Duration(milliseconds: 120),
        child: SizedBox(height: 1, child: ColoredBox(color: color)),
      );
    },
  );
}

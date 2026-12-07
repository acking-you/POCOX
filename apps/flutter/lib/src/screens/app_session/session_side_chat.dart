part of '../app_session_screen.dart';

/// How far past the conversation's end a pull must go to open a side chat.
const double _sidePullThreshold = 72;

/// The pull at the conversation's end that opens a side chat
/// ([showSideChat]); owned by the screen.
class _SidePull {
  /// How far past the end the reader is pulling now; zero at rest.
  final distance = ValueNotifier<double>(0);

  /// Whether the reader's current drag began at the conversation's end;
  /// only such a drag pulls for a side chat.
  bool fromEnd = false;

  /// Whether a side chat sheet is open.
  bool open = false;

  /// Whether letting go now opens a side chat.
  bool get armed => distance.value >= _sidePullThreshold;

  void dispose() => distance.dispose();
}

extension _SessionSideChat on _AppSessionState {
  /// Whether this conversation can have a side chat now: a started Codex
  /// conversation the host can fork as it stands (reachable, not a Guardian
  /// review, its turn forkable).
  bool get _canSideChat =>
      _caps.protocol == 'codex-app-server' && _canFork && _items.isNotEmpty;

  /// Follows a drag past the end of the conversation, for a touch screen.
  ///
  /// Both overscroll idioms count: a clamping list (Android) reports the
  /// pull as overscroll and stays put; a bouncing one (iOS) moves past its
  /// end. Only the reader's own drag that began at the end counts: one
  /// that reaches the end on the way, or a fling that lands there, is still
  /// reading.
  void _trackSidePull(ScrollNotification event) {
    if (_isDesktop || _sidePull.open || event.metrics.axis != Axis.vertical) {
      return;
    }
    if (event is ScrollStartNotification) {
      _sidePull.fromEnd =
          event.dragDetails != null &&
          event.metrics.pixels >= event.metrics.maxScrollExtent - 1;
      return;
    }
    if (!_sidePull.fromEnd) return;
    final pull = _sidePull.distance;
    double? next;
    if (event is OverscrollNotification &&
        event.dragDetails != null &&
        event.overscroll > 0) {
      next = pull.value + event.overscroll;
    } else if (event is ScrollUpdateNotification && event.dragDetails != null) {
      final past = event.metrics.pixels - event.metrics.maxScrollExtent;
      if (past > 0) {
        next = past;
      } else if (pull.value > 0) {
        // Dragging back toward the conversation takes the pull back.
        next = math.max(0, pull.value + (event.scrollDelta ?? 0));
      }
    }
    if (next == null) return;
    // A pull at a gap reads the missing history instead (see
    // [_onTranscriptScroll]), and only a conversation that can have a side
    // chat offers one.
    if (_rows.lastOrNull is HistoryGap || !_canSideChat) next = 0;
    final wasArmed = _sidePull.armed;
    pull.value = next;
    if (!wasArmed && _sidePull.armed) {
      unawaited(HapticFeedback.selectionClick());
    }
  }

  /// The finger left the conversation: past the threshold, a side chat opens.
  void _releaseSidePull() {
    final armed = _sidePull.armed;
    _sidePull.distance.value = 0;
    if (!armed || !_canSideChat) return;
    unawaited(HapticFeedback.mediumImpact());
    unawaited(_openSideChat());
  }

  /// Opens a side chat of this conversation, one at a time.
  Future<void> _openSideChat() async {
    final threadId = _threadId;
    if (threadId == null || _sidePull.open) return;
    _sidePull.open = true;
    try {
      await showSideChat(
        context: context,
        api: ref.read(bridgeApiProvider),
        serviceKey: widget.serviceKey,
        threadId: threadId,
      );
    } finally {
      _sidePull.open = false;
    }
  }

  /// What a pull at the end promises, rising with it from above the
  /// composer: "pull" until letting go would open, then "release".
  Widget _sidePullHint(AppLocalizations l10n) => IgnorePointer(
    child: ValueListenableBuilder<double>(
      valueListenable: _sidePull.distance,
      builder: (context, pulled, _) {
        if (pulled <= 4) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        final progress = (pulled / _sidePullThreshold).clamp(0.0, 1.0);
        final armed = progress >= 1;
        return Center(
          child: Opacity(
            opacity: progress,
            child: Transform.translate(
              offset: Offset(0, 12 * (1 - progress)),
              child: Material(
                key: const Key('side-chat-pull-hint'),
                color: armed
                    ? scheme.primaryContainer
                    : floatingSurface(scheme),
                elevation: 2,
                shape: const StadiumBorder(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        armed ? AppIcons.forum_outlined : AppIcons.arrow_upward,
                        size: 16,
                        color: armed
                            ? scheme.onPrimaryContainer
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        armed ? l10n.sideChatRelease : l10n.sideChatPull,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: armed
                              ? scheme.onPrimaryContainer
                              : scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

part of '../app_session_screen.dart';

/// How far past the conversation's end a pull must open it to fill the
/// indicator, so that letting go opens a side chat.
const double _sidePullThreshold = 80;

/// The pull at the conversation's end that opens a side chat
/// ([showSideChat]); owned by the screen.
class _SidePull {
  /// How far the conversation is pulled past its end now; zero at rest.
  final distance = ValueNotifier<double>(0);

  /// Whether the reader's current drag pulls for a side chat: it began at
  /// the end of a conversation that can have one.
  bool pulling = false;

  /// Whether the finger has let go of a pull and the end is closing again;
  /// the indicator closes with it.
  bool settling = false;

  /// Whether a side chat sheet is open.
  bool open = false;

  /// The transcript's physics: room to pull past the end on a platform
  /// whose lists do not bounce.
  late final physics = SidePullPhysics(
    pulling: () => pulling,
    parent: const AlwaysScrollableScrollPhysics(),
  );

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

  /// Follows a pull past the end of the conversation, on a touch screen.
  ///
  /// Only the reader's own drag that began at the end pulls: a swipe that
  /// reaches the end on the way, or a fling that lands there, is still
  /// reading. While it pulls, the end opens like a rubber band on every
  /// platform ([SidePullPhysics]), and how far it is open is the pull.
  void _trackSidePull(ScrollNotification event) {
    if (_isDesktop || _sidePull.open || event.metrics.axis != Axis.vertical) {
      return;
    }
    final pull = _sidePull;
    final metrics = event.metrics;
    if (event is ScrollStartNotification) {
      // A fling or the spring back after a pull starts no pull of its own.
      if (event.dragDetails == null) return;
      // A pull at a gap reads the missing history instead (see
      // [_onTranscriptScroll]).
      pull
        ..settling = false
        ..pulling =
            _canSideChat &&
            _rows.lastOrNull is! HistoryGap &&
            metrics.pixels >= metrics.maxScrollExtent - 1;
      if (!pull.pulling) pull.distance.value = 0;
      return;
    }
    if (event is ScrollEndNotification) {
      pull
        ..settling = false
        ..distance.value = 0;
      return;
    }
    if (event is! ScrollUpdateNotification) return;
    final open = math.max(0.0, metrics.pixels - metrics.maxScrollExtent);
    if (pull.settling) {
      // Once let go it only closes, even where a fling carries it on.
      pull.distance.value = math.min(pull.distance.value, open);
      if (open == 0) pull.settling = false;
    } else if (pull.pulling) {
      final wasArmed = pull.armed;
      pull.distance.value = open;
      if (!wasArmed && pull.armed) {
        unawaited(HapticFeedback.selectionClick());
      }
    }
  }

  /// The finger left the conversation: a full pull opens a side chat, any
  /// other closes as the end springs back.
  void _releaseSidePull({bool cancelled = false}) {
    final pull = _sidePull;
    if (!pull.pulling) return;
    final open = pull.armed && !cancelled && _canSideChat;
    pull
      ..pulling = false
      ..settling = !open;
    if (!open) return;
    pull.distance.value = 0;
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

  /// What a pull at the end shows, centred in the space it opens between
  /// the conversation and the composer: "pull" while the ring fills, then
  /// "release" over a filled disc.
  Widget _sidePullHint(AppLocalizations l10n) => IgnorePointer(
    child: ValueListenableBuilder<double>(
      valueListenable: _sidePull.distance,
      builder: (context, pulled, _) {
        if (pulled <= 2) return const SizedBox.shrink();
        final progress = pulled / _sidePullThreshold;
        return SizedBox(
          key: const Key('side-chat-pull-hint'),
          // The space under the conversation's last row is the end's own
          // padding plus the pull.
          height: 12 + pulled,
          child: OverflowBox(
            maxHeight: double.infinity,
            child: SidePullIndicator(
              progress: progress,
              label: progress >= 1 ? l10n.sideChatRelease : l10n.sideChatPull,
            ),
          ),
        );
      },
    ),
  );
}

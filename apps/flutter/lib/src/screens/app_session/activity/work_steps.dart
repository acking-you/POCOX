part of '../activity_cards.dart';

/// The whole of a turn's work behind one line: "已处理 2m 31s ›".
///
/// Deliberately quieter than a message: a small pill, not a bordered card,
/// because it appears in every turn and must not out-shout the answers it
/// sits above. Nothing unfolds in the conversation: a tap opens the steps in
/// a sheet ([showTurnSteps]). Folded, it still shows the pictures the work
/// looked at and, while the turn runs, the step it is on.
class TurnWorkCard extends StatelessWidget {
  /// Creates the fold for one turn's work.
  const TurnWorkCard({
    super.key,
    required this.work,
    this.active = false,
    this.turnRunning = false,
  });

  /// Whether this is the current segment of the running turn.
  final bool active;

  /// Whether the conversation has a turn running at all.
  final bool turnRunning;

  /// The activity to fold away.
  final TurnWork work;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final label = turnWorkLabel(work, l10n, active: active);
    final running = active && work.streaming;
    // While a turn runs, only its current segment says what it is doing: a
    // step that streams on in an earlier one (a server the agent left running
    // in the background) would otherwise speak for the rest of the turn.
    final live = work.streaming && (active || !turnRunning);
    final touch = !isDesktop;
    final reviews = work.reviews;
    void open() => unawaited(showTurnSteps(context, work));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The fold header: a small pill with an icon, so "the agent did work
        // here" is a recognisable object rather than a grey caption. It turns
        // the accent while the turn runs.
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Material(
            color: running
                ? softWash(scheme)
                : scheme.surfaceContainer.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(kControlRadius),
            child: InkWell(
              key: const Key('turn-work-toggle'),
              mouseCursor: clickable,
              borderRadius: BorderRadius.circular(kControlRadius),
              onTap: open,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: touch ? 9 : 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (running)
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.6,
                          color: signalColor(scheme),
                        ),
                      )
                    else
                      Icon(
                        AppIcons.construction_rounded,
                        size: 14,
                        color: muted,
                      ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: running
                              ? signalColor(scheme)
                              : scheme.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (reviews.total > 0) ...[
                      const SizedBox(width: 8),
                      // Reviews made on the user's behalf are visible from
                      // the closed fold; a refusal turns the mark red.
                      Tooltip(
                        message: l10n.reviewResult,
                        child: Row(
                          key: const Key('turn-work-reviews'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              reviews.refused > 0
                                  ? AppIcons.gpp_bad_outlined
                                  : AppIcons.verified_user_outlined,
                              size: 13,
                              color: reviews.refused > 0 ? scheme.error : muted,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              '${reviews.total}',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: reviews.refused > 0
                                        ? scheme.error
                                        : muted,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(width: 4),
                    Icon(
                      AppIcons.keyboard_arrow_right_rounded,
                      size: 16,
                      color: muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (live) ?_latest(work, open),
        StepImageStrip(items: work.items),
      ],
    );
  }
}

/// What a running turn is doing now, under its fold: the newest step still
/// running, else the newest step, on one line; a compaction says so as it
/// would in the conversation. Prose the agent wrote on the way is not a step
/// and is skipped.
Widget? _latest(TurnWork work, VoidCallback open) {
  TranscriptItem? now;
  for (final item in work.items.reversed) {
    if (item.type == 'agentMessage') continue;
    now ??= item;
    if (item.streaming) {
      now = item;
      break;
    }
  }
  return switch (now) {
    null => null,
    TranscriptItem(type: 'contextCompaction') => KeyedSubtree(
      key: const Key('turn-work-latest'),
      child: activityRow(now),
    ),
    _ => _LatestStep(item: now, onTap: open),
  };
}

/// The step a running turn is on, one muted line under its fold.
class _LatestStep extends StatelessWidget {
  const _LatestStep({required this.item, required this.onTap});

  final TranscriptItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final meta = activityMeta(item.type, l10n);
    final summary = stepSummary(item);
    return InkWell(
      key: const Key('turn-work-latest'),
      mouseCursor: clickable,
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
        child: Row(
          children: [
            Icon(meta.icon, size: 14, color: muted),
            const SizedBox(width: 7),
            Flexible(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: meta.label),
                    if (summary.value.isNotEmpty)
                      TextSpan(
                        text: '  ${summary.value}',
                        style: summary.prose
                            ? null
                            : TextStyle(
                                fontFamily: monoFontFamily,
                                fontFamilyFallback: monoCjkFallback,
                                fontSize: 11.5,
                              ),
                      ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

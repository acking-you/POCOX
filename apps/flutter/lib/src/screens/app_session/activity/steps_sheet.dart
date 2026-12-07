part of '../activity_cards.dart';

/// Opens [work]'s steps in a resizable sheet on a phone, a dialog on a wide
/// window ([showResizableSheet]): every step in order, each opening in place
/// to its full input and output.
///
/// It follows the turn: steps that arrive while it is open join it, and a
/// reader at its end keeps seeing the newest.
Future<void> showTurnSteps(BuildContext context, TurnWork work) {
  final scopes = CarriedScopes.of(context);
  return showResizableSheet<void>(
    context: context,
    builder: (_, controller) =>
        _TurnSteps(work: work, scopes: scopes, controller: controller),
  );
}

/// What a turn's work is called on its fold and in its sheet: the steps
/// underway while [active], how long it took once the server says, or else
/// how many steps it took.
String turnWorkLabel(
  TurnWork work,
  AppLocalizations l10n, {
  required bool active,
}) {
  // Missing timing is common for interrupted or imported turns; it is not
  // evidence that historical work is still running.
  final ms = work.durationMs;
  return switch (ms) {
    _ when active => l10n.turnProcessing(work.items.length),
    final d? => l10n.turnProcessed(formatElapsed((d / 1000).round())),
    _ => l10n.turnActivityCount(work.items.length),
  };
}

/// The body of [showTurnSteps].
class _TurnSteps extends StatefulWidget {
  /// Shows [work], kept current through [scopes].
  const _TurnSteps({
    required this.work,
    required this.scopes,
    required this.controller,
  });

  /// The work as it was when the sheet opened.
  final TurnWork work;

  /// The conversation's scopes, captured as the sheet opened.
  final CarriedScopes scopes;

  /// The sheet's scroll controller; null in a dialog ([showResizableSheet]).
  final ScrollController? controller;

  @override
  State<_TurnSteps> createState() => _TurnStepsState();
}

class _TurnStepsState extends State<_TurnSteps> {
  /// How far above its end a reader still counts as watching the newest
  /// step: about one row.
  static const _followSlack = 48.0;

  late TurnWork _work = widget.work;

  /// The steps opened in place.
  final _open = <String>{};

  /// The dialog's own controller; a sheet's comes from the sheet.
  ScrollController? _own;

  ScrollController get _scroll =>
      widget.controller ?? (_own ??= ScrollController());

  TranscriptContext? get _transcript => widget.scopes.transcript;

  @override
  void initState() {
    super.initState();
    _transcript?.changes?.addListener(_refresh);
    // A running turn opens on what it is doing now.
    if (_work.streaming) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _toEnd());
    }
  }

  @override
  void dispose() {
    _transcript?.changes?.removeListener(_refresh);
    _own?.dispose();
    super.dispose();
  }

  bool get _atEnd {
    final scroll = _scroll;
    if (!scroll.hasClients) return true;
    final position = scroll.position;
    return position.pixels >= position.maxScrollExtent - _followSlack;
  }

  void _toEnd() {
    final scroll = _scroll;
    if (!mounted || !scroll.hasClients) return;
    scroll.jumpTo(scroll.position.maxScrollExtent);
  }

  void _refresh() {
    final transcript = _transcript;
    if (transcript == null || !mounted) return;
    final first = _work.items.first.id;
    // A history reload that no longer has this work keeps showing what it
    // last said, each step as fresh as the transcript still has it.
    final items =
        transcript.workFrom?.call(first) ??
        [
          for (final item in _work.items)
            transcript.itemById?.call(item.id) ?? item,
        ];
    final follow = items.length > _work.items.length && _atEnd;
    setState(() => _work = TurnWork(items, showDuration: _work.showDuration));
    if (follow) WidgetsBinding.instance.addPostFrameCallback((_) => _toEnd());
  }

  void _toggle(String id) => setState(() {
    if (!_open.remove(id)) _open.add(id);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final items = _work.items;
    final running = _work.streaming;
    bool isStep(int i) =>
        i < items.length && activityRow(items[i]) is ActivityCard;
    final body = ResizableSheetBody(
      key: const Key('turn-steps'),
      controller: _scroll,
      handle: widget.controller != null,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (running) ...[
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: signalColor(scheme),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Flexible(
            child: Text(
              turnWorkLabel(_work, l10n, active: running),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 0, 16, 0),
          sliver: SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, i) {
              final item = items[i];
              // Plans, edits, notes and prose keep their own rows; the
              // steps form the timeline.
              if (!isStep(i)) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: activityRow(item),
                );
              }
              return _TimelineStep(
                key: ValueKey('steps-row-${item.id}'),
                item: item,
                open: _open.contains(item.id),
                first: i == 0 || !isStep(i - 1),
                last: !isStep(i + 1),
                onToggle: () => _toggle(item.id),
              );
            },
          ),
        ),
      ],
    );
    return widget.scopes.over(context, body);
  }
}

/// One step on the sheet's timeline: what the agent did on one line, and a
/// tap away from all of it, opened in place.
class _TimelineStep extends StatelessWidget {
  const _TimelineStep({
    super.key,
    required this.item,
    required this.open,
    required this.first,
    required this.last,
    required this.onToggle,
  });

  final TranscriptItem item;

  /// Whether it shows its full input and output.
  final bool open;

  /// Whether no step comes before it on the timeline.
  final bool first;

  /// Whether no step follows it on the timeline.
  final bool last;

  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final meta = activityMeta(item.type, l10n);
    final summary = stepSummary(item);
    final images = stepImages(item);
    final openable = summary.openable;
    final Widget below = open
        ? Padding(
            padding: const EdgeInsets.only(left: 38, bottom: 12),
            child: StepContent(item: item),
          )
        : images.isNotEmpty
        ? Padding(
            padding: const EdgeInsets.only(left: 38, bottom: 8),
            child: StepImageStrip(items: [item]),
          )
        : const SizedBox(width: double.infinity);
    // The line joining this step's icon to its neighbours': above the icon
    // from the row's top, below it to the row's bottom, whatever opened
    // under it.
    Widget line({required double top, double? height}) => Positioned(
      left: 13.4,
      top: top,
      height: height,
      bottom: height == null ? 0 : null,
      child: SizedBox(
        width: 1.2,
        child: ColoredBox(color: muted.withValues(alpha: 0.3)),
      ),
    );
    return Stack(
      children: [
        if (!first) line(top: 0, height: 7),
        if (!last) line(top: 31),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: ValueKey('steps-open-${item.id}'),
              mouseCursor: openable ? clickable : null,
              borderRadius: BorderRadius.circular(10),
              onTap: openable ? onToggle : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 28,
                      height: 22,
                      child: Icon(
                        meta.icon,
                        size: 18,
                        color: activityTint(item.type, scheme),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: meta.label,
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            if (summary.value.isNotEmpty)
                              TextSpan(
                                text: '  ${summary.value}',
                                style: summary.prose
                                    ? TextStyle(color: muted)
                                    : TextStyle(
                                        fontFamily: monoFontFamily,
                                        fontFamilyFallback: monoCjkFallback,
                                        fontSize: 13,
                                        color: muted,
                                      ),
                              ),
                          ],
                        ),
                        maxLines: open ? 4 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 22,
                      child: Center(
                        child: item.streaming
                            ? SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                  color: muted,
                                ),
                              )
                            : openable
                            ? AnimatedRotation(
                                turns: open ? 0.25 : 0,
                                duration: Motion.of(context, Motion.fast),
                                curve: Motion.move,
                                child: Icon(
                                  AppIcons.chevron_right,
                                  size: 18,
                                  color: muted.withValues(alpha: 0.7),
                                ),
                              )
                            : const SizedBox(width: 18),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: Motion.of(context, Motion.fast),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: below,
            ),
          ],
        ),
      ],
    );
  }
}

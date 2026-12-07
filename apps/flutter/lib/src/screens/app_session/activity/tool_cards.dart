part of '../activity_cards.dart';

/// One glyph in a message's hover action row.
///
/// A washed square on hover rather than a bare icon: the reference app's row of
/// actions reads as a set of small controls, and an icon that only changes ink
/// gives no target to aim at under a pointer.
class MessageAction extends StatefulWidget {
  const MessageAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  State<MessageAction> createState() => _MessageActionState();
}

class _MessageActionState extends State<MessageAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onPressed,
          child: Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              // Off-state is the wash at zero alpha, not transparent: Material
              // lerps through transparent BLACK, which flashes a dark box.
              color: _hovered
                  ? scheme.surfaceContainerHigh
                  : scheme.surfaceContainerHigh.withValues(alpha: 0),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              widget.icon,
              size: 15,
              color: _hovered ? scheme.onSurface : onSurfaceMuted(scheme),
            ),
          ),
        ),
      ),
    );
  }
}

/// What one line says about a step: its command, query or tool, or a peek
/// of its output; whether that is [prose] (reasoning, rendered as
/// Markdown elsewhere) rather than literal text; and whether the step is
/// worth opening for more.
({String value, bool prose, bool openable}) stepSummary(TranscriptItem item) {
  final title = item.title.trim();
  final detail = item.text.trim();
  // Reasoning is prose the model wrote in Markdown (its summaries open with
  // a `**bold**` header); everything else here is literal output — a command
  // line, a tool payload, a diff — where a `*` means an asterisk and the
  // monospace column matters. Only the prose gets rendered as Markdown.
  final prose = item.type == 'reasoning';
  final raw = title.isNotEmpty
      ? title
      : detail
            .split('\n')
            .firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');
  final value = prose ? markdownPlainPreview(raw) : raw;
  // Worth opening when there's detail, a value too long for its line, or a
  // picture to see larger.
  final openable =
      detail.isNotEmpty || value.length > 56 || stepImages(item).isNotEmpty;
  return (value: value, prose: prose, openable: openable);
}

/// A card for a tool / activity item (web search, command, file edit,
/// MCP/skill call, reasoning, …): one line saying what the agent did, the
/// pictures the step involved as thumbnails, and a tap away from its full
/// input and output in a sheet ([showStepDetails]).
class ActivityCard extends StatelessWidget {
  const ActivityCard({super.key, required this.item});
  final TranscriptItem item;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final meta = activityMeta(item.type, l10n);
    final muted = scheme.onSurfaceVariant;
    final summary = stepSummary(item);
    final value = summary.value;
    final prose = summary.prose;
    final images = stepImages(item);
    final openable = summary.openable;

    // One idiom on every width: a soft card per step, its icon tinted by the
    // kind of work. (Desktop used to hang steps off a left rail; next to the
    // fold that read as stray lines rather than structure.)
    final doc = MediaQuery.sizeOf(context).width >= docLayoutWidth;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      decoration: stepCardDecoration(scheme),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: ValueKey('step-open-${item.id}'),
            mouseCursor: clickable,
            onTap: openable ? () => showStepDetails(context, item) : null,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: doc ? 8 : 10,
              ),
              child: Row(
                children: [
                  Icon(
                    meta.icon,
                    size: doc ? 16 : 17,
                    color: activityTint(item.type, scheme),
                  ),
                  SizedBox(width: doc ? 9 : 10),
                  Text(
                    meta.label,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (value.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: prose
                            ? TextStyle(fontSize: 12.5, color: muted)
                            : TextStyle(
                                fontFamily: monoFontFamily,
                                fontFamilyFallback: monoCjkFallback,
                                fontSize: 12,
                                color: muted,
                              ),
                      ),
                    ),
                  ] else
                    const Spacer(),
                  if (item.streaming)
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: muted,
                      ),
                    )
                  else if (openable)
                    Icon(
                      AppIcons.chevron_right,
                      size: 18,
                      color: muted.withValues(alpha: 0.7),
                    ),
                ],
              ),
            ),
          ),
          if (images.isNotEmpty)
            StepImageStrip(
              items: [item],
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            ),
        ],
      ),
    );
  }
}

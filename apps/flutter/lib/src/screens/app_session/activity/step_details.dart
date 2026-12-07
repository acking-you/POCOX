part of '../activity_cards.dart';

/// Opens [item]'s full input and output: a bottom sheet on a phone, a dialog
/// on a wide window.
///
/// The sheet follows the step while it streams: it re-reads the row from the
/// conversation ([TranscriptContext.itemById]) whenever the transcript
/// changes, so a running command's output keeps arriving in it.
Future<void> showStepDetails(BuildContext context, TranscriptItem item) {
  // The sheet is another route, outside the conversation's scope, so it takes
  // the scope along as it opens.
  final scope = TranscriptContext.peek(context);
  return showAdaptivePanel<void>(
    context: context,
    maxWidth: 760,
    scrollable: false,
    builder: (_) => StepDetails(item: item, scope: scope),
  );
}

/// The body of [showStepDetails].
class StepDetails extends StatefulWidget {
  /// Shows [item], kept current through [scope].
  const StepDetails({super.key, required this.item, this.scope});

  /// The step as it was when the sheet opened.
  final TranscriptItem item;

  /// The conversation the step belongs to, when there is one to follow.
  final TranscriptContext? scope;

  @override
  State<StepDetails> createState() => _StepDetailsState();
}

class _StepDetailsState extends State<StepDetails> {
  late TranscriptItem _item = widget.item;

  @override
  void initState() {
    super.initState();
    widget.scope?.changes?.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.scope?.changes?.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    // A history reload replaces rows; one that no longer exists keeps
    // showing what it last said.
    final current = widget.scope?.itemById?.call(_item.id) ?? _item;
    if (mounted) setState(() => _item = current);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final item = _item;
    final meta = activityMeta(item.type, l10n);
    final tint = activityTint(item.type, scheme);
    final title = item.title.trim();
    final detail = item.text.trim();
    final images = stepImages(item);
    final prose = item.type == 'reasoning';
    final scope = widget.scope;
    return SingleChildScrollView(
      key: const Key('step-details'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(meta.icon, size: 17, color: tint),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  meta.label,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (item.streaming) ...[
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  l10n.running,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          if (images.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: MessageImagesView(
                key: const Key('step-details-images'),
                images: images,
                hostImageLoader: scope?.hostImageLoader,
                cacheScope: scope?.imageCacheScope,
                previewSide: 280,
                tileSide: 120,
              ),
            ),
          if (prose)
            MarkdownView(
              data: [title, detail].where((s) => s.isNotEmpty).join('\n\n'),
            )
          else if (title.isNotEmpty || detail.isNotEmpty)
            StepBody(item: item, bounded: false),
        ],
      ),
    );
  }
}

/// The pictures of [items]' steps as a strip of thumbnails, so a picture a
/// step looked at or returned is seen in the conversation, not just named.
/// Empty when none has one.
class StepImageStrip extends StatelessWidget {
  /// Shows the pictures of [items], at most [limit] of them.
  const StepImageStrip({
    super.key,
    required this.items,
    this.limit = 12,
    this.padding = EdgeInsets.zero,
  });

  /// The steps, in order.
  final List<TranscriptItem> items;

  /// Most pictures shown.
  final int limit;

  /// Space around a strip that is shown.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final images = <ResolvedImage>[];
    for (final item in items) {
      images.addAll(stepImages(item));
      if (images.length >= limit) break;
    }
    if (images.isEmpty) return const SizedBox.shrink();
    final scope = TranscriptContext.maybeOf(context);
    return Padding(
      padding: padding,
      child: MessageImagesView(
        images: images.take(limit).toList(),
        hostImageLoader: scope?.hostImageLoader,
        cacheScope: scope?.imageCacheScope,
        previewSide: 140,
        tileSide: kAttachmentTileSide,
      ),
    );
  }
}

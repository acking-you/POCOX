part of '../activity_cards.dart';

/// Opens [item]'s full input and output in a resizable sheet on a phone, a
/// dialog on a wide window ([showResizableSheet]).
///
/// The sheet follows the step while it streams: it re-reads the row from the
/// conversation ([TranscriptContext.itemById]) whenever the transcript
/// changes, so a running command's output keeps arriving in it.
Future<void> showStepDetails(BuildContext context, TranscriptItem item) {
  final scopes = CarriedScopes.of(context);
  return showResizableSheet<void>(
    context: context,
    builder: (_, controller) =>
        _StepDetails(item: item, scopes: scopes, controller: controller),
  );
}

/// The conversation's scopes a row reads, captured where a sheet opens: the
/// sheet is another route, outside them, so it provides them again.
class CarriedScopes {
  /// Captures the scopes around [context].
  CarriedScopes.of(BuildContext context)
    : transcript = TranscriptContext.peek(context),
      features = context.getInheritedWidgetOfExactType<SessionFeatureScope>(),
      links = context.getInheritedWidgetOfExactType<SessionLinkScope>();

  /// The conversation the rows belong to, when there is one to follow.
  final TranscriptContext? transcript;

  /// The provider features the rows adapt to.
  final SessionFeatureScope? features;

  /// Where the rows' links open.
  final SessionLinkScope? links;

  /// [child] under the captured scopes. An edit opened in review from it
  /// first closes the sheet [sheet] it is in, which would cover the review.
  Widget over(BuildContext sheet, Widget child) {
    var out = transcript?.over(child) ?? child;
    final features = this.features;
    if (features != null) {
      final review = features.onReviewChange;
      out = SessionFeatureScope(
        guardianReviews: features.guardianReviews,
        onReviewChange: review == null
            ? null
            : (id) {
                Navigator.of(sheet).pop();
                review(id);
              },
        child: out,
      );
    }
    final links = this.links;
    if (links != null) out = SessionLinkScope(open: links.open, child: out);
    return out;
  }
}

/// The body of [showStepDetails].
class _StepDetails extends StatefulWidget {
  /// Shows [item], kept current through [scopes].
  const _StepDetails({
    required this.item,
    required this.scopes,
    required this.controller,
  });

  /// The step as it was when the sheet opened.
  final TranscriptItem item;

  /// The conversation's scopes, captured as the sheet opened.
  final CarriedScopes scopes;

  /// The sheet's scroll controller; null in a dialog ([showResizableSheet]).
  final ScrollController? controller;

  @override
  State<_StepDetails> createState() => _StepDetailsState();
}

class _StepDetailsState extends State<_StepDetails> {
  late TranscriptItem _item = widget.item;

  TranscriptContext? get _transcript => widget.scopes.transcript;

  @override
  void initState() {
    super.initState();
    _transcript?.changes?.addListener(_refresh);
  }

  @override
  void dispose() {
    _transcript?.changes?.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    // A history reload replaces rows; one that no longer exists keeps
    // showing what it last said.
    final current = _transcript?.itemById?.call(_item.id) ?? _item;
    if (mounted) setState(() => _item = current);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final item = _item;
    final meta = activityMeta(item.type, l10n);
    final body = ResizableSheetBody(
      controller: widget.controller,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(meta.icon, size: 18, color: activityTint(item.type, scheme)),
          const SizedBox(width: 8),
          Flexible(child: Text(meta.label, overflow: TextOverflow.ellipsis)),
          if (item.streaming) ...[
            const SizedBox(width: 10),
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
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          sliver: SliverToBoxAdapter(
            child: StepContent(key: const Key('step-details'), item: item),
          ),
        ),
      ],
    );
    return widget.scopes.over(context, body);
  }
}

/// A step's full input and output: the pictures it involved, then its
/// command, arguments and output, or the reasoning it wrote.
class StepContent extends StatelessWidget {
  /// Shows all of [item].
  const StepContent({super.key, required this.item});

  /// The step.
  final TranscriptItem item;

  @override
  Widget build(BuildContext context) {
    final title = item.title.trim();
    final detail = item.text.trim();
    final images = stepImages(item);
    final scope = TranscriptContext.maybeOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        if (item.type == 'reasoning')
          MarkdownView(
            data: [title, detail].where((s) => s.isNotEmpty).join('\n\n'),
          )
        else if (title.isNotEmpty || detail.isNotEmpty)
          StepBody(item: item, bounded: false),
      ],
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

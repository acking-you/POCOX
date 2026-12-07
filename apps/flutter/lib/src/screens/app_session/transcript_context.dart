/// What a conversation's rows share with the sheets and viewers they open: how
/// to read a host image, and when the transcript changed.
///
/// Belongs here: state a row needs from its screen that is not about one item.
/// A sheet opened from a row lives in another route, outside this scope, so it
/// captures the scope when it opens ([TranscriptContext.peek]).
library;

import 'package:flutter/widgets.dart';
import 'package:pocox/src/ide_context.dart';
import 'package:pocox/src/screens/app_session/transcript_model.dart';
import 'package:pocox/src/widgets/message_images.dart';

/// The conversation around a row.
class TranscriptContext extends InheritedWidget {
  /// Scopes [child] to one conversation.
  const TranscriptContext({
    super.key,
    this.hostImageLoader,
    this.imageCacheScope,
    this.changes,
    this.itemById,
    this.workFrom,
    required super.child,
  });

  /// Reads a host-side image; null leaves host images as filename chips.
  final HostImageLoader? hostImageLoader;

  /// Host and conversation identity of [hostImageLoader]'s reads.
  final Object? imageCacheScope;

  /// Notifies whenever the transcript's items changed, so a sheet showing
  /// one of them follows it while it streams.
  final Listenable? changes;

  /// The current row with this id, when the transcript still has one. A
  /// history reload replaces rows, so a sheet asks for its item again.
  final TranscriptItem? Function(String id)? itemById;

  /// The steps of the turn's work that begins with the row with this id, as
  /// the transcript holds them now, so a sheet of them follows the turn.
  final List<TranscriptItem>? Function(String firstId)? workFrom;

  /// The same scope over [child]: for a sheet, another route, to provide
  /// what the rows in it read.
  TranscriptContext over(Widget child) => TranscriptContext(
    hostImageLoader: hostImageLoader,
    imageCacheScope: imageCacheScope,
    changes: changes,
    itemById: itemById,
    workFrom: workFrom,
    child: child,
  );

  /// The scope of [context], rebuilding it when the scope changes.
  static TranscriptContext? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TranscriptContext>();

  /// The scope of [context] without depending on it: for a sheet that
  /// captures it once as it opens.
  static TranscriptContext? peek(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TranscriptContext>();

  @override
  bool updateShouldNotify(TranscriptContext oldWidget) =>
      hostImageLoader != oldWidget.hostImageLoader ||
      imageCacheScope != oldWidget.imageCacheScope ||
      changes != oldWidget.changes ||
      itemById != oldWidget.itemById ||
      workFrom != oldWidget.workFrom;
}

/// The pictures a step involves, in order: what its tool returned (an ACP
/// read of an image, an MCP screenshot), or the image a Codex `imageView`
/// step looked at, by its host path.
///
/// Only typed content and the viewed path count. A path merely written in a
/// tool's output is never read, the rule the host's image route keeps too.
List<ResolvedImage> stepImages(TranscriptItem item) {
  if (item.images.isNotEmpty) return item.images;
  final path = item.title.trim();
  if (item.type == 'imageView' && looksLikeImagePath(path)) {
    return [ResolvedImage.hostFile(path)];
  }
  return const [];
}

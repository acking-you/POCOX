/// A side chat: a quick question about a conversation, asked in a sheet over
/// it, that leaves the conversation as it was.
///
/// The host forks the conversation into a temporary, read-only thread that
/// knows everything said so far as reference ([BridgeApi.appSideChatStart]).
/// Nothing here is saved: closing the sheet ends the thread, and nothing of it
/// reaches the conversation or this device's cache.
///
/// Belongs here: the sheet and the small transcript it keeps. The gesture and
/// the menu entry that open it live with the session screen.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:pocox/l10n/gen/app_localizations.dart';
import 'package:pocox/src/app_icons.dart';
import 'package:pocox/src/bridge_api.dart';
import 'package:pocox/src/error_format.dart';
import 'package:pocox/src/screens/app_session/activity_cards.dart';
import 'package:pocox/src/screens/app_session/transcript_context.dart';
import 'package:pocox/src/screens/app_session/transcript_model.dart';
import 'package:pocox/src/theme.dart';
import 'package:pocox/src/widgets/adaptive_sheet.dart';
import 'package:pocox/src/widgets/app_dialog.dart';
import 'package:pocox/src/widgets/markdown_view.dart';
import 'package:pocox/src/widgets/message_images.dart';

/// Opens a side chat of [threadId] on [serviceKey]: a tall sheet on a phone,
/// a dialog on a wide window. Completes once it is closed and ended.
Future<void> showSideChat({
  required BuildContext context,
  required BridgeApi api,
  required String serviceKey,
  required String threadId,
}) {
  final size = MediaQuery.sizeOf(context);
  final scheme = Theme.of(context).colorScheme;
  // Pictures in its steps load the way the conversation's do.
  final scope = TranscriptContext.peek(context);
  Widget sheet() => SideChatSheet(
    api: api,
    serviceKey: serviceKey,
    threadId: threadId,
    hostImageLoader: scope?.hostImageLoader,
    imageCacheScope: scope?.imageCacheScope,
  );
  if (size.width < kDesktopPanelWidth) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      barrierColor: Colors.black.withValues(
        alpha: scheme.brightness == Brightness.light ? 0.28 : 0.4,
      ),
      builder: (c) => Padding(
        // The composer stays above the keyboard.
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: FractionallySizedBox(heightFactor: 0.92, child: sheet()),
      ),
    );
  }
  return showAppDialog<void>(
    context: context,
    builder: (c) => Dialog(
      clipBehavior: Clip.antiAlias,
      backgroundColor: floatingSurface(scheme),
      child: SizedBox(
        width: 620,
        height: math.min(760, size.height * 0.8),
        child: Padding(padding: const EdgeInsets.only(top: 12), child: sheet()),
      ),
    ),
  );
}

/// The side chat itself: it starts the side thread, follows it, and ends it
/// when it goes away.
class SideChatSheet extends StatefulWidget {
  /// Creates a side chat of [threadId].
  const SideChatSheet({
    super.key,
    required this.api,
    required this.serviceKey,
    required this.threadId,
    this.hostImageLoader,
    this.imageCacheScope,
  });

  /// The bridge the conversation is reached through.
  final BridgeApi api;

  /// The service hosting the conversation.
  final String serviceKey;

  /// The conversation the side chat asks about.
  final String threadId;

  /// Reads a host image a step shows; null leaves it as a filename.
  final HostImageLoader? hostImageLoader;

  /// Identity of [hostImageLoader]'s reads.
  final Object? imageCacheScope;

  @override
  State<SideChatSheet> createState() => _SideChatSheetState();
}

class _SideChatSheetState extends State<SideChatSheet> {
  /// The side thread, once the host started it.
  String? _side;
  bool _starting = true;
  Object? _startError;

  /// Whether a turn of the side thread runs, and which.
  bool _running = false;
  bool _sending = false;
  String? _turnId;
  String? _turnError;

  final List<TranscriptItem> _items = [];
  final Map<String, int> _index = {};
  int _localSeq = 0;

  /// Ticks when [_items] change, for a step's details sheet opened from here.
  final _changes = ValueNotifier<int>(0);
  final _input = TextEditingController();
  final _scroll = ScrollController();
  StreamSubscription<AppEvent>? _events;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    final side = _side;
    // Closing is discarding: the host ends the thread and lets it go.
    if (side != null) unawaited(_end(side));
    _changes.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _end(String side) async {
    try {
      await widget.api.appSideChatClose(widget.serviceKey, side);
    } catch (_) {
      // The connection went first; the host ended the thread with it.
    }
  }

  Future<void> _start() async {
    setState(() {
      _starting = true;
      _startError = null;
    });
    try {
      final side = await widget.api.appSideChatStart(
        widget.serviceKey,
        widget.threadId,
      );
      if (!mounted) {
        // Closed while it started: end it at once.
        await _end(side);
        return;
      }
      _events = widget.api
          .appEvents(widget.serviceKey, threadId: side)
          .listen(_onEvent);
      setState(() {
        _side = side;
        _starting = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _starting = false;
          _startError = error;
        });
      }
    }
  }

  void _update(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    _changes.value++;
    WidgetsBinding.instance.addPostFrameCallback((_) => _followEnd());
  }

  void _followEnd() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    // Only while the reader is at (or near) the end: one who scrolled up to
    // reread stays where they are.
    if (position.maxScrollExtent - position.pixels > 160) return;
    _scroll.jumpTo(position.maxScrollExtent);
  }

  void _onEvent(AppEvent e) {
    final side = _side;
    // Service-wide events pass the thread filter; only the side thread's
    // count here.
    if (side == null || e.threadId != side) return;
    switch (e.kind) {
      case 'turn/started':
        _update(() {
          _running = true;
          _sending = false;
          _turnId = e.turnId;
          _turnError = null;
        });
      case 'turn/completed' || 'turn/failed':
        final failure = e.kind == 'turn/failed'
            ? (e.text ?? '')
            : _turnFailure(e.raw);
        _update(() {
          _running = false;
          _sending = false;
          _turnId = null;
          for (final item in _items) {
            item.streaming = false;
          }
          if (failure != null) {
            _turnError = failure.trim().isEmpty
                ? AppLocalizations.of(context).turnFailed
                : failure.trim();
          }
        });
      default:
        if (e.kind.startsWith('item/')) _onItem(e);
    }
  }

  /// The failure a completed turn reports, or null when it did not fail.
  String? _turnFailure(String raw) {
    try {
      final turn = (jsonDecode(raw) as Map?)?['turn'];
      if (turn is! Map || turn['status'] != 'failed') return null;
      final error = turn['error'];
      return error is Map && error['message'] is String
          ? error['message'] as String
          : '';
    } catch (_) {
      return null;
    }
  }

  void _onItem(AppEvent e) {
    final id = e.itemId, type = e.itemType;
    // The question shows from the moment it is sent; the boundary the host
    // set before it is not part of the chat.
    if (id == null || type == null || type == 'userMessage') return;
    final kind = e.kind.toLowerCase();
    final delta = kind.contains('delta');
    final running =
        kind.contains('started') ||
        delta ||
        kind.endsWith('/progress') ||
        kind.endsWith('/patchupdated');
    _update(() {
      final at = _index[id];
      if (at == null) {
        _index[id] = _items.length;
        _items.add(
          TranscriptItem(
            id: id,
            type: type,
            title: e.title ?? '',
            text: e.text ?? '',
            diff: e.diff,
            images: resolveImageUrls(e.images),
            imageUrls: e.images,
            streaming: running,
            turnId: e.turnId ?? _turnId ?? '',
          ),
        );
        return;
      }
      final item = _items[at]..type = type;
      if (type == 'fileChange') item.diff = e.diff;
      if ((e.title ?? '').isNotEmpty) item.title = e.title!;
      if (delta && !e.textIsSnapshot) {
        item.text += e.text ?? '';
      } else if ((e.text ?? '').isNotEmpty || !item.isAgent) {
        item.text = e.text ?? '';
      }
      if (!listEquals(item.imageUrls, e.images) &&
          (!delta || e.images.isNotEmpty)) {
        item.imageUrls = e.images;
        item.images = resolveImageUrls(e.images);
      }
      item.streaming = running;
    });
  }

  Future<void> _send() async {
    final side = _side;
    final text = _input.text.trim();
    if (side == null || text.isEmpty || _running || _sending) return;
    _input.clear();
    _update(() {
      _sending = true;
      _turnError = null;
      final id = 'side-user-${_localSeq++}';
      _index[id] = _items.length;
      _items.add(TranscriptItem(id: id, type: 'userMessage', text: text));
    });
    try {
      // Stated with every turn, not only at the fork: this chat has nowhere
      // to answer an approval, so it never asks and never writes.
      await widget.api.appTurnStart(
        widget.serviceKey,
        side,
        text,
        approvalPolicy: 'never',
        sandbox: 'read-only',
      );
    } catch (error) {
      _update(() {
        _sending = false;
        _turnError = friendlyError(error);
      });
    }
  }

  Future<void> _stop() async {
    final side = _side;
    if (side == null) return;
    try {
      await widget.api.appTurnInterrupt(
        widget.serviceKey,
        side,
        turnId: _turnId,
      );
    } catch (error) {
      _update(() => _turnError = friendlyError(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return TranscriptContext(
      hostImageLoader: widget.hostImageLoader,
      imageCacheScope: widget.imageCacheScope,
      changes: _changes,
      itemById: (id) => switch (_index[id]) {
        final at? => _items[at],
        null => null,
      },
      child: Column(
        key: const Key('side-chat'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.sideChatTitle,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.sideChatSubtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('side-chat-close'),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(AppIcons.close),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: theme.colorScheme.outlineVariant),
          Expanded(child: _body(l10n)),
          _composer(l10n),
        ],
      ),
    );
  }

  Widget _body(AppLocalizations l10n) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    if (_starting) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(height: 12),
            Text(l10n.sideChatStarting, style: TextStyle(color: muted)),
          ],
        ),
      );
    }
    final failed = _startError;
    if (failed != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.sideChatFailed(friendlyError(failed)),
                key: const Key('side-chat-error'),
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.error),
              ),
              const SizedBox(height: 12),
              TextButton(onPressed: _start, child: Text(l10n.retry)),
            ],
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.forum_outlined, size: 28, color: muted),
              const SizedBox(height: 12),
              Text(
                l10n.sideChatEmpty,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
            ],
          ),
        ),
      );
    }
    final waiting =
        (_running || _sending) &&
        !_items.any((item) => item.isAgent && item.streaming);
    return SelectionArea(
      child: ListView(
        key: const Key('side-chat-transcript'),
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        children: [
          for (final item in _items) _row(item),
          if (waiting)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: muted,
                  ),
                ),
              ),
            ),
          if (_turnError case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error,
                key: const Key('side-chat-turn-error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(TranscriptItem item) {
    final scheme = Theme.of(context).colorScheme;
    if (item.isUser) {
      return Align(
        key: ValueKey(item.id),
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(left: 48, top: 6, bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            // The sheet floats, so the bubble is a tile a step off it.
            color: floatingTile(scheme),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(item.text),
        ),
      );
    }
    if (item.type == 'agentMessage') {
      return Padding(
        key: ValueKey(item.id),
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: MarkdownView(data: item.text),
      );
    }
    return KeyedSubtree(key: ValueKey(item.id), child: activityRow(item));
  }

  Widget _composer(AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    final ready = _side != null;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                key: const Key('side-chat-input'),
                controller: _input,
                enabled: ready,
                autofocus: true,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => unawaited(_send()),
                decoration: InputDecoration(
                  hintText: l10n.sideChatInputHint,
                  filled: true,
                  fillColor: floatingTile(scheme),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (_running)
              IconButton.filledTonal(
                key: const Key('side-chat-stop'),
                tooltip: l10n.stop,
                icon: const Icon(AppIcons.stop_rounded),
                onPressed: () => unawaited(_stop()),
              )
            else
              ListenableBuilder(
                listenable: _input,
                builder: (context, _) => IconButton.filled(
                  key: const Key('side-chat-send'),
                  tooltip: l10n.send,
                  icon: const Icon(AppIcons.arrow_upward),
                  onPressed: ready && !_sending && _input.text.trim().isNotEmpty
                      ? () => unawaited(_send())
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

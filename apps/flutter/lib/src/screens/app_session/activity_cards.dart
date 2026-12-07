/// Rows for the agent *doing* something: tool calls, plans, and the turn
/// progress they roll up into.
///
/// Belongs here: a widget for a non-message `TranscriptItem`, and the plan
/// parsing those rows share. Messages live in `transcript_view.dart`.
///
/// Note the direction of the dependency: `transcript_view.dart` imports this,
/// because a message row can embed an activity card, and not the reverse.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'approval_review.dart';
import 'approval_review_card.dart';
import 'package:flutter/services.dart';
import 'package:pocox/l10n/gen/app_localizations.dart';
import 'package:pocox/src/desktop_theme.dart';
import 'package:pocox/src/fonts.dart';
import 'package:pocox/src/git_diff.dart';
import 'package:pocox/src/screens/app_session/diff_view.dart';
import 'package:pocox/src/screens/app_session/model_feedback.dart';
import 'package:pocox/src/screens/app_session/step_body.dart';
import 'package:pocox/src/screens/app_session/transcript_context.dart';
import 'package:pocox/src/screens/app_session/transcript_model.dart';
import 'package:pocox/src/motion.dart';
import 'package:pocox/src/theme.dart';
import 'package:pocox/src/widgets/app_toast.dart';
import 'package:pocox/src/widgets/links.dart';
import 'package:pocox/src/widgets/adaptive_sheet.dart';
import 'package:pocox/src/widgets/markdown_view.dart';
import 'package:pocox/src/widgets/message_images.dart';
import 'package:pocox/src/widgets/status_dots.dart';
import 'package:pocox/src/app_icons.dart';
import 'package:pocox/src/widgets/glass.dart';
import 'package:pocox/src/widgets/change_counts.dart';

part 'activity/file_changes.dart';
part 'activity/notices.dart';
part 'activity/plans.dart';
part 'activity/step_details.dart';
part 'activity/steps_sheet.dart';
part 'activity/tool_cards.dart';
part 'activity/work_model.dart';
part 'activity/work_steps.dart';

/// Provider features the transcript rows below adapt to. Absent means the
/// Codex defaults: Guardian reviews recognised.
class SessionFeatureScope extends InheritedWidget {
  const SessionFeatureScope({
    super.key,
    this.guardianReviews = true,
    this.onReviewChange,
    required super.child,
  });

  /// Whether Guardian review envelopes render as review cards.
  final bool guardianReviews;

  /// Open an edit (a `fileChange` item, by id) in the session's review;
  /// null where there is no review to open it in.
  final ValueChanged<String>? onReviewChange;

  static SessionFeatureScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessionFeatureScope>();

  @override
  bool updateShouldNotify(SessionFeatureScope oldWidget) =>
      guardianReviews != oldWidget.guardianReviews ||
      onReviewChange != oldWidget.onReviewChange;
}

/// The widget for one non-message transcript row.
///
/// The single place an activity item's type picks its widget. Both the flat
/// transcript (via `MessageView`) and the turn-work fold render rows through
/// here, so a new item kind cannot be handled in one place and missed in the
/// other — a compaction shown as a bare tool row inside the fold is exactly how
/// that went wrong once.
Widget activityRow(TranscriptItem item) => switch (item.type) {
  'autoApprovalReview' => _autoApprovalReview(item),
  'fileChange' => FileChangeCard(key: ValueKey(item.id), item: item),
  'plan' => PlanCard(key: ValueKey(item.id), item: item),
  'contextCompaction' => _CompactionNotice(key: ValueKey(item.id), item: item),
  'interrupted' => _InterruptedNotice(key: ValueKey(item.id)),
  'modelError' => ModelErrorCard(key: ValueKey(item.id), body: item.text),
  'reasoningOutput' => ReasoningOutputView(
    key: ValueKey(item.id),
    text: item.text,
  ),
  // An ACP host retains bounded history: its missing beginning is shown as a
  // gap, never as the conversation's start.
  'historyGap' => _HistoryGapNotice(key: ValueKey(item.id)),
  // Content the host could not keep (an oversized image, diff or input) or
  // could not deliver: said where it happened, never silently dropped.
  'contentOmitted' => ContentOmittedNotice(
    key: ValueKey(item.id),
    reasons: item.text,
  ),
  // Prose the agent wrote on its way to the answer (a preamble before a tool
  // batch). It reads as prose, not as a one-line tool row — an `ActivityCard`
  // would show a truncated peek of a paragraph.
  'agentMessage' => _PreambleProse(key: ValueKey(item.id), item: item),
  _ => ActivityCard(key: ValueKey(item.id), item: item),
};

Widget _autoApprovalReview(TranscriptItem item) {
  final review = AutoApprovalReview.parse(item.text);
  if (review == null) return ActivityCard(key: ValueKey(item.id), item: item);
  return ApprovalReviewCard(
    key: ValueKey(item.id),
    raw: item.text,
    request: review.request,
    result: review.result,
    status: review.status,
    compact: true,
  );
}

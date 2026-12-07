/// The pull at a conversation's end that opens a side chat: the indicator
/// that fills as the reader pulls, and the scroll physics that give the
/// end room to pull into where the platform does not already.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pocox/src/app_icons.dart';

/// What a pull past the conversation's end shows in the space it opens: a
/// ring that fills with [progress], then a filled disc once letting go
/// would open a side chat, over a [label] saying which.
class SidePullIndicator extends StatelessWidget {
  /// Creates the indicator for a pull [progress] of the way to opening.
  const SidePullIndicator({
    super.key,
    required this.progress,
    required this.label,
  });

  /// How far the pull is toward opening, from 0; 1 or more means letting
  /// go opens a side chat.
  final double progress;

  /// "Pull" or "release", as [progress] says.
  final String label;

  /// Whether letting go now opens a side chat.
  bool get armed => progress >= 1;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = scheme.onSurface;
    return Opacity(
      // It arrives with the pull rather than at its first pixel.
      opacity: (progress * 2.5).clamp(0.0, 1.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(end: armed ? 1.0 : 0.0),
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            builder: (context, fill, _) => Transform.scale(
              // Filling pops the disc a little, as a press would.
              scale: 1 + 0.12 * math.sin(math.pi * fill),
              child: CustomPaint(
                painter: _RingPainter(
                  progress: progress.clamp(0.0, 1.0),
                  fill: fill,
                  track: ink.withValues(alpha: 0.12),
                  ink: ink,
                ),
                child: SizedBox.square(
                  dimension: 40,
                  child: Icon(
                    AppIcons.forum_outlined,
                    size: 18,
                    color: Color.lerp(
                      scheme.onSurfaceVariant,
                      scheme.surface,
                      fill,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: armed ? ink : scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.fill,
    required this.track,
    required this.ink,
  });

  final double progress;
  final double fill;
  final Color track;
  final Color ink;

  static const double _stroke = 2.5;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - _stroke / 2;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, line..color = track);
    if (progress > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * progress,
        false,
        line..color = ink,
      );
    }
    if (fill > 0) {
      canvas.drawCircle(
        center,
        radius + _stroke / 2,
        Paint()..color = ink.withValues(alpha: ink.a * fill),
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress ||
      old.fill != fill ||
      old.track != track ||
      old.ink != ink;
}

/// Gives the end of a list room to pull into, as iOS does, while [pulling]
/// says the reader is pulling for a side chat; otherwise, and wherever the
/// platform's physics already bounce, it changes nothing.
///
/// Past the end the list gives like a rubber band, with iOS's friction, and
/// once the finger lets go the platform's physics bring it back.
class SidePullPhysics extends ScrollPhysics {
  /// Creates the physics; [pulling] is asked on every move.
  const SidePullPhysics({required this.pulling, super.parent});

  /// Whether the reader's current drag pulls for a side chat.
  final bool Function() pulling;

  static const _rubber = BouncingScrollPhysics();

  @override
  SidePullPhysics applyTo(ScrollPhysics? ancestor) =>
      SidePullPhysics(pulling: pulling, parent: buildParent(ancestor));

  bool get _bounces {
    for (var physics = parent; physics != null; physics = physics.parent) {
      if (physics is BouncingScrollPhysics) return true;
    }
    return false;
  }

  bool get _stretching => !_bounces && pulling();

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    final past = position.pixels - position.maxScrollExtent;
    if (!_stretching || past <= 0) {
      return super.applyPhysicsToUserOffset(position, offset);
    }
    final friction = _rubber.frictionFactor(past / position.viewportDimension);
    // A finger moving up (negative) pulls further; down eases back, and
    // whatever is left once the end is reached scrolls as usual.
    if (offset < 0) return offset * friction;
    final back = offset * friction;
    return back <= past ? back : past + (offset - past / friction);
  }

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    // The end may be pulled past; everything else is the platform's.
    if (_stretching && value > position.maxScrollExtent) return 0;
    return super.applyBoundaryConditions(position, value);
  }
}
